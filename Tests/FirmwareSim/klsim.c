// Runs the real Firmware/keyloom.c against a model of the wireless module and the radio, the way
// kick75-fw/analysis/klsim/sim.c does, but driven step by step from the tests.
#include "klsim.h"
#include <stdio.h>
#include <stdlib.h>

#define section(name) used // a Mach-O object has no ".ram0.keyloom": keep the variable, drop the placement
#include "../../Firmware/keyloom.c"
#undef section

RCC_TypeDef     sim_rcc = {(1u << 27) | (1u << 26)};
IWDG_TypeDef    sim_iwdg;
USBDriver       USB_DRIVER;
DEV_INFO_STRUCT dev_info    = {.link_mode = 0, .rf_state = RF_CONNECT, .rf_baterry = 87};
user_config_t   user_config = {.sleep_enable = 1};
uint8_t         bytekb_report_buf[8];
uint8_t         uart_bit_report_buf[32];
bool            f_dial_sw_init_ok = true;
bool            f_wakeup_prepare  = false;
uint16_t        no_act_time       = 0;

static uint32_t s_now;
uint32_t        timer_read32(void) { return s_now; }
uint32_t        matrix_get_row(uint8_t row) { return 0; }

static uint8_t  s_keymap[8 * MATRIX_ROWS * MATRIX_COLS * 2];
static uint8_t  s_macros[2384];
static int      s_jumps;
uint8_t         dynamic_keymap_get_layer_count(void) { return 8; }
void            dynamic_keymap_get_buffer(uint16_t off, uint16_t n, uint8_t *d) { memcpy(d, s_keymap + off, n); }
uint8_t         dynamic_keymap_macro_get_count(void) { return 16; }
uint16_t        dynamic_keymap_macro_get_buffer_size(void) { return sizeof(s_macros); }
void            dynamic_keymap_macro_get_buffer(uint16_t off, uint16_t n, uint8_t *d) { memcpy(d, s_macros + off, n); }
void            __real_raw_hid_send(uint8_t *data, uint8_t length) {}

// VIA as far as the tests use it.
void raw_hid_receive(uint8_t *data, uint8_t length) {
    if (via_command_kb(data, length)) return;
    int o = ((data[1] * MATRIX_ROWS + data[2]) * MATRIX_COLS + data[3]) * 2;
    int m = (data[1] << 8) | data[2];
    switch (data[0]) {
        case 0x04: data[4] = s_keymap[o]; data[5] = s_keymap[o + 1]; break;
        case 0x05: s_keymap[o] = data[4]; s_keymap[o + 1] = data[5]; break;
        case 0x0E: if (m + data[3] <= (int)sizeof(s_macros)) memcpy(&data[4], s_macros + m, data[3]); break;
        case 0x0F: if (m + data[3] <= (int)sizeof(s_macros)) memcpy(s_macros + m, &data[4], data[3]); break;
        case 0x08:
            if (data[1] == 3) {
                switch (data[2]) {
                    case 1: data[3] = 202; break;
                    case 2: data[3] = 4; break;
                    case 3: data[3] = 103; break;
                    case 4: data[3] = 129; data[4] = 121; break;
                }
            } else if (data[1] == 0) {
                via_custom_value_command_kb(data, length);
            }
            break;
        case 0x0B: s_jumps++; break;
        default: data[0] = 0xFF;
    }
    __wrap_raw_hid_send(data, length);
}

// ---------------------------------------------------------------------------------------------------
// Radio and module model, as in sim.c

enum { EV_MODULE_LED, EV_STS_REPLY, EV_UPLINK };
typedef struct { uint32_t t; int kind; uint8_t v; } ev_t;
static ev_t            s_evq[4096];
static int             s_evn;
static uint8_t         s_module_led;
static uint32_t        s_down_last, s_up_last;
static int             s_loss;
static klsim_uplink_fn s_uplink;
static void           *s_context;

static void schedule(uint32_t t, int kind, uint8_t v) {
    if (s_evn >= (int)(sizeof(s_evq) / sizeof(s_evq[0]))) { fprintf(stderr, "klsim: event queue full\n"); abort(); }
    s_evq[s_evn++] = (ev_t){t, kind, v};
}

// The receiver (or the Bluetooth link) holds the host's LED byte until the keyboard transmits, and passes
// it down with the reply; without traffic it goes down on the link's own slower schedule.
typedef struct { uint32_t written, by; uint8_t v; } pend_t;
static pend_t  s_pend[256];
static uint8_t s_pend_head, s_pend_tail;
static void    deliver_down(bool keyboard_sent) {
    while (s_pend_head != s_pend_tail) {
        pend_t *p = &s_pend[s_pend_tail];
        if (!(keyboard_sent && s_now >= p->written + 2) && s_now < p->by) break;
        uint32_t t = s_now + 1;
        if (t <= s_down_last) t = s_down_last + 1;
        s_down_last = t;
        schedule(t, EV_MODULE_LED, p->v);
        s_pend_tail++;
    }
}

void uart_send_report(uint8_t type, uint8_t *buf, uint8_t size) {
    static int last = -1;
    if (dev_info.link_mode == LINK_USB || dev_info.rf_state != RF_CONNECT) return;
    if (buf[1] == last) return; // measured: a report the same as the one before is not sent
    last = buf[1];
    deliver_down(true);
    if (rand() % 1000 < s_loss) return;
    uint32_t t = s_now + 5 + rand() % 11;
    if (t <= s_up_last) t = s_up_last + 1;
    s_up_last = t;
    schedule(t, EV_UPLINK, buf[1]);
}

uint8_t uart_send_cmd(uint8_t cmd, uint8_t wait_ack, uint8_t delayms) {
    if (cmd == CMD_RF_STS_SYSC) schedule(s_now + 1, EV_STS_REPLY, 0);
    return 0;
}

static void step(void) {
    s_now++;
    if (dev_info.rf_state == RF_CONNECT) deliver_down(false); // asleep, nothing gets down
    for (int i = 0; i < s_evn;) {
        if (s_evq[i].t > s_now) { i++; continue; }
        ev_t e = s_evq[i];
        s_evq[i] = s_evq[--s_evn];
        if (e.kind == EV_MODULE_LED) s_module_led = e.v;
        else if (e.kind == EV_UPLINK) { if (s_uplink) s_uplink(s_context, e.v); }
        else {
            uint8_t f[10] = {0x5A, CMD_RF_STS_SYSC, 0, 5, dev_info.link_mode, dev_info.rf_state, s_module_led, dev_info.rf_charge, 87, 0};
            kl_note_rx(f, 10);
            if (dev_info.rf_state == RF_CONNECT && (f[6] & 0xF8) == 0 && !kl_led_frozen()) dev_info.rf_led = f[6];
        }
    }
    if (s_now % 10 == 0 && no_act_time < 0xFFFF) no_act_time++;
    if (f_wakeup_prepare && no_act_time < 10) f_wakeup_prepare = false;
    if (s_now % 200 == 0) uart_send_cmd(CMD_RF_STS_SYSC, 1, 1);
    if (s_now % 50 == 0 && no_act_time <= 2000) uart_send_report(CMD_RPT_BYTE_KB, bytekb_report_buf, 8);
    kl_watchdog();
    kl_task();
}

// ---------------------------------------------------------------------------------------------------

void klsim_start(int link, unsigned seed, klsim_uplink_fn uplink, void *context) {
    srand(seed);
    dev_info.link_mode = (uint8_t)link;
    s_uplink           = uplink;
    s_context          = context;
    for (size_t i = 0; i < sizeof(s_keymap); i++) s_keymap[i] = (uint8_t)(i * 37 + 11);
    const char m[] = "hello\0\x01\x02\x04\x03world\0\0\0\0\0\0\0\0\0\0\0\0\0\0";
    memcpy(s_macros, m, sizeof(m) - 1);
}

void     klsim_run_until(uint32_t ms) { while (s_now < ms) step(); }
uint32_t klsim_now(void) { return s_now; }
void     klsim_host_led(uint8_t v) {
    if (dev_info.link_mode == LINK_RF_24 && (v & 0xF8)) return; // the 2.4G receiver drops these
    s_pend[s_pend_head++] = (pend_t){s_now + 1 + rand() % 3, s_now + 30 + rand() % 40, v};
}
void    klsim_set_link(int link) { dev_info.link_mode = (uint8_t)link; }
void    klsim_set_uplink_loss(int per_mille) { s_loss = per_mille; }
void    klsim_set_connected(bool on) { dev_info.rf_state = on ? RF_CONNECT : 0; }
bool    klsim_session_open(void) { return dl_state != DL_IDLE; }
int     klsim_bootloader_jumps(void) { return s_jumps; }
uint8_t klsim_keymap(int o) { return s_keymap[o]; }
void    klsim_set_keymap(int o, uint8_t v) { s_keymap[o] = v; }
uint8_t klsim_macro(int o) { return s_macros[o]; }
void    klsim_set_macro(int o, uint8_t v) { s_macros[o] = v; }
int     klsim_keymap_size(void) { return sizeof(s_keymap); }
int     klsim_macro_size(void) { return sizeof(s_macros); }
