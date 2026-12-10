// Keyloom link for the NuPhy Kick75.
//
// Lets the Keyloom app read and change the keyboard's settings, and follow its battery, over 2.4G and
// Bluetooth as well as over the cable, through standard HID reports only. The wireless module, the
// receiver and the receiver's own vendor interface are left alone.
//
// Host to keyboard: the host writes the keyboard LED output report. The wireless module hands that byte to
// us in its status answer (CMD_RF_STS_SYSC), which we ask for every 5 ms while a session is open. Each
// change of the byte is one symbol, and each is acknowledged before the host writes the next one, so the
// host never writes faster than we read. Over 2.4G only the low three bits get through: a symbol is a
// base-7 digit, (new - old - 1) mod 8, three digits to a byte. Over Bluetooth all eight bits do: bit 7
// flips on every symbol and bits 6..0 carry data, packed low bit first.
//
// A session opens when the byte changes three times in a row by 0x01, 0x04, 0x01 (Num Lock, Scroll Lock,
// Num Lock; Caps Lock untouched) or by 0x04, 0x01, 0x04, each change acknowledged, within 2 s. A keyboard
// that sleeps says nothing, so the host cannot open a session; a first change of 0x04 wakes it, a first
// change of 0x01 does not, so the host can ask without waking it. While it is open the byte is not
// shown as Caps Lock. It closes when the host says so, with the real lock state, or when nothing has
// happened for 3 s. Until the byte holds the real state again it is still not shown; the first change
// after the session is the host putting it back.
//
// Host frame: [n][payload, n bytes][CRC-8 of n and payload]. Payload: [request id][command][arguments].
//
// Keyboard to host: one symbol per keyboard report, in the boot report's reserved byte, sent only while no
// key is held. 0 means nothing. 0x1X is an acknowledgement: bits 2..0 echo the byte we saw (see ack())
// and bit 3 is set while the session is open; the host matches it by the echo. 0x2T, then 0x3T, start a
// frame of type T; either is enough. Anything with bits 7..6 set is frame data: bits 7..6 count 1, 2, 3, 1, ... from the start of the
// frame, so the host can drop repeats and notice a gap, and bits 5..0 carry six bits of the frame, high
// bits first, the last symbol padded with zeros. After every 7 data symbols, and after the last ones,
// comes their XOR, so the host can rebuild one lost symbol in each group. A frame that loses more fails
// its check and is asked for again.
//
// Keyboard frame, after its start symbol: [n][payload, n bytes][CRC-16/CCITT-FALSE of the type, n and the
// payload, high byte first]. n is at least 2, so the first group is always whole.
//
// While a session is open we keep transmitting (nothing, or the last symbol again), because the receiver
// and the Bluetooth link pass the host's byte down sooner while the keyboard sends.
//
// Status is pushed when the link, connection or charge state changes and when the battery has changed and
// 20 s have passed, each time twice in case one is lost, but only within 30 s of a key press, so a push
// can never wake a computer that went to sleep. A change while nobody types goes out with the next key
// press. The host asks whenever it wants to know more; answers are never held back, because the host is
// awake when it asks. Only commands that change or read settings count as use of the keyboard and keep
// it from sleeping; asking for status does not.
//
// Over the cable the status and diagnostics answer VIA custom get, channel 0, value 0x40.
//
// The module also runs the independent watchdog (about 4 s) and leaves breadcrumbs in RAM that is not
// cleared at start-up, so after a watchdog reset the status block tells where the keyboard was stuck.
#include <string.h>
#include "quantum.h"
#include "via.h"
#include "raw_hid.h"
#include "dynamic_keymap.h"
#include "hal_usb.h"
#include "usb_main.h"
#include "ansi.h"
#include "keyloom.h"

#define KL_PROTO 1

extern DEV_INFO_STRUCT dev_info;
extern user_config_t   user_config;
extern uint8_t         bytekb_report_buf[8];
extern uint8_t         uart_bit_report_buf[32];
extern bool            f_dial_sw_init_ok;
extern bool            f_wakeup_prepare;
extern uint16_t        no_act_time;

void    uart_send_report(uint8_t report_type, uint8_t *report_buf, uint8_t report_size);
uint8_t uart_send_cmd(uint8_t cmd, uint8_t wait_ack, uint8_t delayms);
void    __real_raw_hid_send(uint8_t *data, uint8_t length);

// Timing, ms
#define FAST_POLL_MS   5
#define SYNC_WINDOW_MS 2000
#define ALERT_MS       2000
#define FRAME_GAP_MS   1500 // a frame that stalls this long is dropped
#define SESSION_IDLE_MS 3000
#define UL_INTERVAL_MS 6
#define UL_REPEAT_MS   25
#define PUSH_WINDOW    3000 // no_act_time ticks of 10 ms: pushes only this soon after a key press

// Host commands
#define CMD_VIA   0x01
#define CMD_INFO  0x02
#define CMD_READ  0x03
#define CMD_CLOSE 0x04

// Keyboard frame types
#define UL_REPLY 1
#define UL_CHUNK 2
#define UL_STATE 3
#define UL_NAK   4

// Uplink symbols
#define SYM_ACK    0x10
#define SYM_START  0x20
#define SYM_START2 0x30

#define CHUNK_SIZE 32 // bytes of a region in one chunk; one read asks for at most 32 chunks

// Status flags
#define FLAG_IDLE           0x01 // the 6 minute idle state; the keyboard sleeps in it if sleep is on
#define FLAG_SLEEP_ON       0x02
#define FLAG_HOST_SUSPENDED 0x04
#define FLAG_USB_ACTIVE     0x10

// ---------------------------------------------------------------------------------------------------
// Watchdog and breadcrumbs

#define KEEP_MAGIC 0x4B4C4F4Fu

typedef struct {
    uint32_t         magic;
    volatile uint8_t crumb;
    uint8_t          wdg_crumb;  // crumb when the watchdog last reset the keyboard
    uint8_t          wdg_resets; // watchdog resets since power-on
    uint8_t          spare;
} keep_t;

// .ram0 is NOLOAD and only its start (.ram0_clear) is zeroed, so this survives a reset.
static keep_t  keep __attribute__((section(".ram0.keyloom")));
static uint8_t reset_flags; // RCC->CSR bits 31..24 at start-up
static bool    wdg_started;

void kl_crumb(uint8_t where) {
    keep.crumb = where;
}

static void watchdog_start(void) {
    uint32_t csr = RCC->CSR;
    reset_flags  = csr >> 24;
    RCC->CSR |= RCC_CSR_RMVF;
    if (keep.magic != KEEP_MAGIC || (csr & RCC_CSR_PORRSTF)) {
        keep.magic      = KEEP_MAGIC;
        keep.wdg_crumb  = 0;
        keep.wdg_resets = 0;
    } else if (csr & RCC_CSR_IWDGRSTF) {
        keep.wdg_crumb = keep.crumb;
        if (keep.wdg_resets < 255) keep.wdg_resets++;
    }
    IWDG->KR  = 0xCCCC; // start
    IWDG->KR  = 0x5555; // unlock PR and RLR
    IWDG->PR  = 4;      // LSI / 64, about 625 Hz
    IWDG->RLR = 2500;   // about 4 s
    for (uint16_t i = 0; IWDG->SR && i < 20000; i++) {
    }
    IWDG->KR    = 0xAAAA;
    wdg_started = true;
}

void kl_watchdog(void) {
    if (wdg_started) {
        IWDG->KR = 0xAAAA;
    } else {
        watchdog_start();
    }
}

// ---------------------------------------------------------------------------------------------------
// Checksums

static uint8_t crc8(const uint8_t *p, uint8_t n) { // poly 0x07, init 0
    uint8_t crc = 0;
    while (n--) {
        crc ^= *p++;
        for (uint8_t k = 0; k < 8; k++) crc = (crc & 0x80) ? (uint8_t)((crc << 1) ^ 0x07) : (uint8_t)(crc << 1);
    }
    return crc;
}

static uint16_t crc16_add(uint16_t crc, uint8_t b) { // CRC-16/CCITT-FALSE, poly 0x1021, init 0xFFFF
    crc ^= (uint16_t)b << 8;
    for (uint8_t k = 0; k < 8; k++) crc = (crc & 0x8000) ? (uint16_t)((crc << 1) ^ 0x1021) : (uint16_t)(crc << 1);
    return crc;
}

static uint32_t crc32_add(uint32_t crc, const uint8_t *p, uint16_t n) { // as zlib's crc32()
    crc = ~crc;
    while (n--) {
        crc ^= *p++;
        for (uint8_t k = 0; k < 8; k++) crc = (crc >> 1) ^ (0xEDB88320u & (0u - (crc & 1u)));
    }
    return ~crc;
}

static void put16(uint8_t *p, uint16_t v) {
    p[0] = v >> 8;
    p[1] = v & 0xFF;
}

static void put32(uint8_t *p, uint32_t v) {
    put16(p, v >> 16);
    put16(p + 2, v & 0xFFFF);
}

// ---------------------------------------------------------------------------------------------------
// State

enum { DL_IDLE, DL_OPEN, DL_CLOSING };

static uint8_t  batt_raw = 0xFF; // battery as the module reported it, before the firmware's own rounding
static bool     host_suspended;  // the 2.4G receiver said the computer went to sleep
static bool     was_idle;

// downlink
static uint8_t  dl_state;
static uint8_t  dl_link = 0xFF;
static bool     dl_wide;
static bool     led_seen;
static uint8_t  led_last;
static uint8_t  led_kept; // Caps Lock and friends to show while the session runs
static uint32_t dl_activity;
static uint32_t alert_time;
static bool     alert;
static uint32_t poll_timer;
static uint8_t  sync_delta[3];
static uint8_t  sync_before[3];
static uint32_t sync_time[3];

#define RX_MAX 44
static uint8_t  rx_buf[RX_MAX];
static uint8_t  rx_len, rx_need;
static uint16_t rx_acc;
static uint8_t  rx_count;
static bool     rx_bad;
static uint32_t rx_time;

// uplink
static uint8_t  ul_q[256];
static uint8_t  ul_head, ul_tail; // write and read index, wrap with the byte
static uint8_t  ul_frame_left;    // bytes of the current frame still to take from the queue
static uint8_t  ul_frame_type;
static uint16_t ul_bits;          // taken but not yet sent, the low ul_nbits bits
static uint8_t  ul_nbits;
static uint8_t  ul_seq;           // count of the last data symbol, 1..3
static uint8_t  ul_group;         // data symbols since the last parity
static uint8_t  ul_parity;        // their XOR
static bool     ul_parity_due;
static bool     ul_start2_due;
static uint8_t  ul_last;
static uint8_t  ul_repeats;
static uint32_t ul_timer;
static bool     ul_keep;
static bool     ack_pending;
static uint8_t  ack_nibble;

// bulk read
static bool     rd_active;
static uint8_t  rd_id, rd_region;
static uint16_t rd_off, rd_end;
static uint32_t rd_mask;          // chunks still to send, bit i for the one at rd_off + i * CHUNK_SIZE

// pushed status
static uint8_t  st_last[4];
static uint32_t st_time;
static bool     st_force = true;


static void closing_check(void);

// ---------------------------------------------------------------------------------------------------
// Status, 8 bytes, pushed and in INFO; diagnostics, 8 bytes, in INFO only

static uint8_t status_flags(void) {
    uint8_t f = 0;
    if (f_wakeup_prepare) f |= FLAG_IDLE;
    if (user_config.sleep_enable) f |= FLAG_SLEEP_ON;
    if (host_suspended) f |= FLAG_HOST_SUSPENDED;
    if (USB_DRIVER.state == USB_ACTIVE) f |= FLAG_USB_ACTIVE;
    return f;
}

#define STATUS_SIZE 8

static void fill_status(uint8_t *p) {
    p[0] = KL_PROTO;
    p[1] = dev_info.link_mode;
    p[2] = dev_info.rf_state;
    p[3] = dev_info.rf_charge;
    p[4] = batt_raw;
    p[5] = dev_info.rf_baterry;
    p[6] = status_flags();
    p[7] = keep.wdg_resets;
}

static void fill_diag(uint8_t *p) {
    p[0] = reset_flags;
    p[1] = keep.wdg_crumb;
    put32(&p[2], timer_read32() / 1000);
    p[6] = dl_state;
    p[7] = 0;
}

// ---------------------------------------------------------------------------------------------------
// Uplink

static uint8_t ul_used(void) {
    return (uint8_t)(ul_head - ul_tail);
}

static bool ul_busy(void) { // a frame waits or is going out
    return ul_head != ul_tail || ul_nbits || ul_parity_due || ul_start2_due;
}

// Queues [type][n][payload][crc high][crc low]; the type goes out in the start symbol.
static bool ul_push(uint8_t type, const uint8_t *p, uint8_t n) {
    if (n > 250 || 255 - ul_used() < n + 4) return false;
    uint16_t crc = crc16_add(crc16_add(0xFFFF, type), n);
    ul_q[ul_head++] = type;
    ul_q[ul_head++] = n;
    for (uint8_t i = 0; i < n; i++) {
        crc             = crc16_add(crc, p[i]);
        ul_q[ul_head++] = p[i];
    }
    ul_q[ul_head++] = crc >> 8;
    ul_q[ul_head++] = crc & 0xFF;
    return true;
}

static bool any_key_down(void) {
    for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
        if (matrix_get_row(row)) return true;
    }
    return false;
}

static bool reports_empty(void) {
    if (bytekb_report_buf[0]) return false;
    for (uint8_t i = 2; i < 8; i++) {
        if (bytekb_report_buf[i]) return false;
    }
    for (uint8_t i = 0; i < 16; i++) {
        if (uart_bit_report_buf[i]) return false;
    }
    return true;
}

static bool ul_allowed(void) {
    if (!f_dial_sw_init_ok || dev_info.link_mode == LINK_USB || dev_info.rf_state != RF_CONNECT) return false;
    if (f_wakeup_prepare || host_suspended) return false;
    return !any_key_down() && reports_empty();
}

static void ul_send(uint8_t symbol) {
    bytekb_report_buf[1] = symbol; // a real key report puts 0 back
    uart_send_report(CMD_RPT_BYTE_KB, bytekb_report_buf, 8);
}

static void ul_emit(uint8_t symbol) {
    ul_last    = symbol;
    ul_repeats = 4; // the last symbol of a burst goes out twice more, each after a 0 (see ul_tick)
    ul_send(symbol);
}

static void ul_data(uint8_t six) {
    ul_seq = ul_seq == 3 ? 1 : ul_seq + 1;
    ul_emit((uint8_t)(ul_seq << 6) | six);
}

static void ul_tick(void) {
    uint32_t since = timer_elapsed32(ul_timer);
    if (since < UL_INTERVAL_MS || !ul_allowed()) return;

    if (ack_pending) {
        ack_pending = false;
        ul_emit(SYM_ACK | ack_nibble);
        ul_timer = timer_read32();
        return;
    }
    if (ul_start2_due) {
        ul_start2_due = false;
        ul_emit(SYM_START2 | ul_frame_type);
        ul_timer = timer_read32();
        return;
    }
    if (ul_parity_due) {
        ul_data(ul_parity);
        ul_parity_due = false;
        ul_group      = 0;
        ul_parity     = 0;
        if (!ul_frame_left && !ul_nbits && ul_frame_type != UL_STATE) dl_activity = timer_read32(); // the session clock runs from the end of a reply
        ul_timer = timer_read32();
        return;
    }
    if (ul_frame_left || ul_nbits) {
        if (ul_nbits < 6 && ul_frame_left) {
            ul_bits = (uint16_t)(ul_bits << 8) | ul_q[ul_tail++];
            ul_nbits += 8;
            ul_frame_left--;
        }
        uint8_t data;
        if (ul_nbits >= 6) {
            ul_nbits -= 6;
            data = (ul_bits >> ul_nbits) & 0x3F;
        } else {
            data     = (uint8_t)(ul_bits << (6 - ul_nbits)) & 0x3F; // the last bits, padded
            ul_nbits = 0;
        }
        ul_bits &= (1u << ul_nbits) - 1;
        ul_data(data);
        ul_parity ^= data;
        if (++ul_group == 7 || (!ul_frame_left && !ul_nbits)) ul_parity_due = true;
        ul_timer = timer_read32();
        return;
    }
    if (ul_head != ul_tail) { // the next frame
        ul_frame_type = ul_q[ul_tail++];
        ul_frame_left = ul_q[ul_tail] + 3; // n, payload, check
        ul_seq        = 0;
        ul_group      = 0;
        ul_parity     = 0;
        ul_emit(SYM_START | ul_frame_type);
        ul_start2_due = true;
        ul_timer      = timer_read32();
        return;
    }
    // A report the same as the one before never reaches the computer, so a repeat comes after a 0.
    if (ul_repeats && since >= ((ul_repeats & 1) ? UL_INTERVAL_MS : UL_REPEAT_MS)) {
        ul_repeats--;
        ul_send((ul_repeats & 1) ? 0 : ul_last);
        ul_timer = timer_read32();
        return;
    }
    if (dl_state == DL_OPEN || alert) {
        // Keep sending while the host talks to us: the receiver and the Bluetooth link pass the host's
        // byte down sooner while we transmit (2.4G median 33 ms instead of 50). The report alternates
        // between nothing and the last symbol, which the host already has, so each one differs.
        ul_keep = !ul_keep;
        ul_send(ul_keep ? ul_last : 0);
        ul_timer = timer_read32();
        return;
    }
    if (!ul_repeats && bytekb_report_buf[1]) bytekb_report_buf[1] = 0;
}

// ---------------------------------------------------------------------------------------------------
// Commands

static bool via_capturing;

// Linked with -Wl,--wrap=raw_hid_send: VIA's reply stays in the caller's buffer when the tunnel runs it.
void __wrap_raw_hid_send(uint8_t *data, uint8_t length) {
    if (via_capturing) return;
    kl_crumb(0x21);
    __real_raw_hid_send(data, length);
}

bool via_command_kb(uint8_t *data, uint8_t length) {
    kl_crumb(0x20);
    return false;
}

static void via_run(uint8_t *packet) { // 32 bytes, answered in place
    via_capturing = true;
    raw_hid_receive(packet, 32);
    via_capturing = false;
}

static bool via_allowed(const uint8_t *p) {
    switch (p[0]) {
        case id_dynamic_keymap_reset:
        case id_eeprom_reset:
        case id_bootloader_jump:
            return false;
        case id_get_keyboard_value:
            return p[1] != id_switch_matrix_state; // which keys are down: not ours to read
    }
    return true;
}

static uint16_t region_size(uint8_t region) {
    if (region == 0) return (uint16_t)dynamic_keymap_get_layer_count() * MATRIX_ROWS * MATRIX_COLS * 2;
    if (region == 1) return dynamic_keymap_macro_get_buffer_size();
    return 0;
}

static void region_read(uint8_t region, uint16_t off, uint16_t n, uint8_t *dst) {
    if (region == 0) {
        dynamic_keymap_get_buffer(off, n, dst);
    } else {
        dynamic_keymap_macro_get_buffer(off, n, dst);
    }
}

static uint32_t region_crc(uint8_t region, uint16_t size) {
    uint8_t  buf[32];
    uint32_t crc = 0;
    for (uint16_t off = 0; off < size; off += sizeof(buf)) {
        uint16_t n = size - off < sizeof(buf) ? size - off : sizeof(buf);
        region_read(region, off, n, buf);
        crc = crc32_add(crc, buf, n);
    }
    return crc;
}

// Bytes up to and including the terminator of the last macro.
static uint16_t macros_used(void) {
    uint16_t size  = dynamic_keymap_macro_get_buffer_size();
    uint8_t  count = dynamic_keymap_macro_get_count();
    uint8_t  seen  = 0;
    uint8_t  buf[32];
    if (count == 0) return 0;
    for (uint16_t off = 0; off < size; off += sizeof(buf)) {
        uint16_t n = size - off < sizeof(buf) ? size - off : sizeof(buf);
        dynamic_keymap_macro_get_buffer(off, n, buf);
        for (uint16_t i = 0; i < n; i++) {
            if (buf[i] == 0 && ++seen == count) return off + i + 1;
        }
    }
    return size;
}

static uint8_t lighting_value(uint8_t field, uint8_t *second) {
    uint8_t packet[32] = {id_custom_get_value, 3 /* rgb matrix */, field};
    via_run(packet);
    if (second) *second = packet[4];
    return packet[3];
}

static uint8_t fill_info(uint8_t *p) {
    uint16_t keymap = region_size(0);
    uint16_t used   = macros_used();
    p[0]            = KL_PROTO;
    p[1]            = dynamic_keymap_get_layer_count();
    p[2]            = MATRIX_ROWS;
    p[3]            = MATRIX_COLS;
    p[4]            = dynamic_keymap_macro_get_count();
    put16(&p[5], dynamic_keymap_macro_get_buffer_size());
    put16(&p[7], used);
    put32(&p[9], region_crc(0, keymap));
    put32(&p[13], region_crc(1, used));
    p[17] = lighting_value(1, NULL);    // brightness
    p[18] = lighting_value(2, NULL);    // effect
    p[19] = lighting_value(3, NULL);    // speed
    p[20] = lighting_value(4, &p[21]);  // hue, saturation
    fill_status(&p[22]);
    fill_diag(&p[30]);
    return 38;
}

static void nak(uint8_t reason) {
    uint8_t p[2] = {reason, 0};
    ul_push(UL_NAK, p, 2);
}

static void run_command(const uint8_t *p, uint8_t n) {
    uint8_t out[2 + 38];
    uint8_t m = 2;
    if (n < 2) {
        nak(4);
        return;
    }
    rd_active = false; // a new request means the host has given up on any read still running
    if (p[1] == CMD_VIA || p[1] == CMD_READ) no_act_time = 0; // someone is working on the settings
    out[0]    = p[0];
    out[1]    = 0;
    switch (p[1]) {
        case CMD_VIA: {
            uint8_t packet[32] = {0};
            uint8_t k          = n - 2 > 32 ? 32 : n - 2;
            memcpy(packet, &p[2], k);
            if (k == 0 || !via_allowed(packet)) {
                out[1] = 1; // refused
                break;
            }
            via_run(packet);
            uint8_t len = 32; // trailing zeros are left out; the host pads the reply back to 32
            while (len > 1 && packet[len - 1] == 0) len--;
            memcpy(&out[2], packet, len);
            m += len;
            break;
        }
        case CMD_INFO:
            m += fill_info(&out[2]);
            break;
        case CMD_READ: { // [region][offset, 2][length, 2][optional: which chunks, 4, bit i for chunk i]
            if (n < 7) {
                out[1] = 2;
                break;
            }
            uint8_t  region = p[2];
            uint16_t off    = (p[3] << 8) | p[4];
            uint16_t len    = (p[5] << 8) | p[6];
            uint16_t size   = region_size(region);
            if (size == 0 || len == 0 || off > size || len > size - off || len > 32 * CHUNK_SIZE) {
                out[1] = 2;
                break;
            }
            uint8_t chunks = (len + CHUNK_SIZE - 1) / CHUNK_SIZE;
            rd_mask        = chunks == 32 ? 0xFFFFFFFFu : (1u << chunks) - 1;
            if (n >= 11) rd_mask &= ((uint32_t)p[7] << 24) | ((uint32_t)p[8] << 16) | ((uint32_t)p[9] << 8) | p[10];
            rd_active = true;
            rd_id     = p[0];
            rd_region = region;
            rd_off    = off;
            rd_end    = off + len;
            return; // chunks follow, then a reply
        }
        case CMD_CLOSE: // [the lock state to show from now on]
            if (n >= 3 && (p[2] & 0xF8) == 0) {
                led_kept        = p[2];
                dev_info.rf_led = led_kept;
            }
            dl_state = DL_CLOSING;
            closing_check();
            break;
        default:
            out[1] = 3; // unknown
            break;
    }
    ul_push(UL_REPLY, out, m);
}

// One chunk at a time, and only when at most one other frame waits, so a new request is not stuck
// behind a long read.
static void read_tick(void) {
    if (!rd_active || ul_used() > 3 + CHUNK_SIZE + 4) return;
    if (rd_mask == 0) {
        uint8_t done[2] = {rd_id, 0};
        if (ul_push(UL_REPLY, done, 2)) rd_active = false;
        return;
    }
    uint8_t i = 0;
    while (!(rd_mask & (1u << i))) i++;
    uint16_t off = rd_off + (uint16_t)i * CHUNK_SIZE;
    uint16_t n   = rd_end - off > CHUNK_SIZE ? CHUNK_SIZE : rd_end - off;
    uint8_t  chunk[3 + CHUNK_SIZE];
    chunk[0] = rd_id;
    put16(&chunk[1], off);
    region_read(rd_region, off, n, &chunk[3]);
    if (ul_push(UL_CHUNK, chunk, 3 + n)) rd_mask &= ~(1u << i);
}

// ---------------------------------------------------------------------------------------------------
// Downlink

static void rx_reset(void) {
    rx_len = rx_need = 0;
    rx_acc           = 0;
    rx_count         = 0;
}

static void rx_fail(uint8_t reason) {
    rx_reset();
    rx_bad = true; // ignore the rest of this frame, until the host pauses
    nak(reason);
}

static void rx_byte(uint8_t b) {
    if (rx_len == 0) {
        if (b == 0 || b > RX_MAX - 2) {
            rx_fail(1);
            return;
        }
        rx_need = b + 2;
    }
    rx_buf[rx_len++] = b;
    if (rx_len == rx_need) {
        uint8_t total = rx_need;
        rx_reset();
        if (crc8(rx_buf, total - 1) != rx_buf[total - 1]) {
            rx_fail(2);
            return;
        }
        run_command(&rx_buf[1], rx_buf[0]);
    }
}

static void rx_symbol(uint8_t before, uint8_t now) {
    rx_time = timer_read32(); // the frame gap counts from the last symbol of any kind
    if (rx_bad) return;
    if (dl_wide) {
        if (((before ^ now) & 0x80) == 0) {
            rx_fail(3);
            return;
        }
        rx_acc |= (uint16_t)(now & 0x7F) << rx_count;
        rx_count += 7;
        while (rx_count >= 8) {
            uint8_t b = rx_acc & 0xFF;
            rx_acc >>= 8;
            rx_count -= 8;
            rx_byte(b); // a finished frame resets rx_count, which ends the loop
        }
    } else {
        static const uint8_t weight[3] = {1, 7, 49};
        uint8_t              d         = (uint8_t)(now - before - 1) & 7;
        if (d > 6 || (now & 0xF8)) {
            rx_fail(3);
            return;
        }
        rx_acc += d * weight[rx_count++];
        if (rx_count == 3) {
            uint16_t b = rx_acc;
            rx_acc     = 0;
            rx_count   = 0;
            if (b > 255) {
                rx_fail(3);
                return;
            }
            rx_byte(b);
        }
    }
}

// The echo differs from the one before it, so the host can match an acknowledgement by its echo alone,
// whatever the uplink sequence says: data over Bluetooth echoes bits 0, 1 and the flipping bit 7, all
// else echoes bits 0..2.
static void ack(uint8_t raw, bool data_wide) {
    uint8_t echo = data_wide ? (raw & 0x03) | ((raw >> 5) & 0x04) : raw & 0x07;
    ack_nibble   = (dl_state == DL_OPEN ? 0x08 : 0) | echo;
    ack_pending  = true;
}

// While closing, led_kept is shown until the byte holds the real state again.
static void closing_check(void) {
    if (dl_state == DL_CLOSING && led_seen && led_last == led_kept) dl_state = DL_IDLE;
}

static void session_end(void) {
    if (dl_state == DL_OPEN) dl_state = DL_CLOSING;
    closing_check();
    rx_reset();
    rx_bad    = false;
    rd_active = false;
}

static void led_changed(uint8_t before, uint8_t now) {
    uint32_t t = timer_read32();

    if (dl_state == DL_OPEN) {
        dl_activity = t;
        ack(now, dl_wide); // with the session bit as it was when the symbol came, even if it closes it
        rx_symbol(before, now);
        return;
    }
    dl_state = DL_IDLE; // after a session, the first change is the host restoring Caps Lock

    uint8_t delta = before ^ now;
    if (delta != 0x01 && delta != 0x04) {
        sync_delta[0] = sync_delta[1] = sync_delta[2] = 0;
        return;
    }
    for (uint8_t i = 0; i < 2; i++) {
        sync_delta[i]  = sync_delta[i + 1];
        sync_before[i] = sync_before[i + 1];
        sync_time[i]   = sync_time[i + 1];
    }
    sync_delta[2]  = delta;
    sync_before[2] = before;
    sync_time[2]   = t;
    alert          = true;
    alert_time     = t;
    if (f_wakeup_prepare && delta == 0x04) no_act_time = 0; // the host wants us: wake up

    bool sync = (sync_delta[0] == 0x01 && sync_delta[1] == 0x04 && sync_delta[2] == 0x01) ||
                (sync_delta[0] == 0x04 && sync_delta[1] == 0x01 && sync_delta[2] == 0x04);
    if (sync && t - sync_time[0] <= SYNC_WINDOW_MS) {
        sync_delta[0] = sync_delta[1] = sync_delta[2] = 0;
        led_kept        = (sync_before[0] & 0xF8) == 0 ? sync_before[0] : dev_info.rf_led;
        dev_info.rf_led = led_kept; // undo the Num Lock and Scroll Lock steps
        dl_state        = DL_OPEN;
        dl_wide         = dev_info.link_mode >= LINK_BT_1 && dev_info.link_mode <= LINK_BT_3;
        dl_activity     = t;
        rx_reset();
        rx_bad = false;
    }
    ack(now, false);
}

bool kl_led_frozen(void) {
    return dl_state != DL_IDLE;
}

void kl_note_rx(const uint8_t *buf, uint8_t len) {
    if (len < 4) return;
    if (buf[1] == CMD_24G_SUSPEND) {
        host_suspended = true;
        return;
    }
    if (buf[1] != CMD_RF_STS_SYSC || len < 9 || buf[4] != dev_info.link_mode) return;
    if (buf[8] <= 100) batt_raw = buf[8];

    if (dl_link != dev_info.link_mode) { // a new link: forget the old byte and any session
        dl_link = dev_info.link_mode;
        session_end();
        dl_state = DL_IDLE;
        led_seen = false;
    }
    if (buf[5] != RF_CONNECT || dev_info.link_mode == LINK_USB) {
        led_seen = false;
        session_end();
        return;
    }
    uint8_t raw = buf[6];
    if (!led_seen) {
        led_seen = true;
        led_last = raw;
        closing_check();
        return;
    }
    if (raw == led_last) return;
    uint8_t before = led_last;
    led_last       = raw;
    led_changed(before, raw);
}

// ---------------------------------------------------------------------------------------------------
// Status pushes

static void status_tick(void) {
    if (!ul_allowed() || ul_busy() || rd_active) return;
    if (no_act_time >= PUSH_WINDOW) return; // nobody typing: the computer may have gone to sleep

    uint8_t  now[4] = {dev_info.link_mode, dev_info.rf_state, dev_info.rf_charge, batt_raw};
    uint32_t since  = timer_elapsed32(st_time);
    bool     due    = st_force;
    if (memcmp(now, st_last, 3) != 0 && since >= 1000) due = true;
    if (now[3] != st_last[3] && since >= 20000) due = true;
    if (!due) return;

    uint8_t block[STATUS_SIZE];
    fill_status(block);
    if (!ul_push(UL_STATE, block, sizeof(block))) return;
    ul_push(UL_STATE, block, sizeof(block));
    memcpy(st_last, now, sizeof(now));
    st_time  = timer_read32();
    st_force = false;
}

// ---------------------------------------------------------------------------------------------------

void kl_task(void) {
    if (f_wakeup_prepare) {
        if (!was_idle) {
            was_idle = true;
            session_end();
        }
    } else if (was_idle) {
        was_idle = false;
        st_force = true;
    }
    if (no_act_time < 10 && !f_wakeup_prepare) host_suspended = false;
    if (dev_info.link_mode == LINK_USB || !f_dial_sw_init_ok) return;

    if (dl_state == DL_OPEN) {
        if (rx_len || rx_count || rx_bad) {
            if (timer_elapsed32(rx_time) > FRAME_GAP_MS) { // the host stopped mid-frame
                rx_reset();
                rx_bad = false;
            }
        }
        if (!ul_busy() && !rd_active && !ack_pending && timer_elapsed32(dl_activity) > SESSION_IDLE_MS) {
            session_end();
        }
    }
    if (alert && timer_elapsed32(alert_time) > ALERT_MS) alert = false;

    bool fast = (dl_state == DL_OPEN || alert) && dev_info.rf_state == RF_CONNECT && !f_wakeup_prepare;
    if (fast && timer_elapsed32(poll_timer) >= FAST_POLL_MS) {
        poll_timer = timer_read32();
        uart_send_cmd(CMD_RF_STS_SYSC, 0, 0);
    }

    read_tick();
    status_tick();
    ul_tick();
}

// ---------------------------------------------------------------------------------------------------
// Over the cable

void via_custom_value_command_kb(uint8_t *data, uint8_t length) {
    if (length >= 32 && data[0] == id_custom_get_value && data[1] == id_custom_channel && data[2] == 0x40) {
        fill_status(&data[3]);
        fill_diag(&data[3 + STATUS_SIZE]);
        return;
    }
    data[0] = id_unhandled;
}
