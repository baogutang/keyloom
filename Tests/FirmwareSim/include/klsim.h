// The Keyloom firmware (Firmware/keyloom.c, compiled as it is) on a model of the Kick75's wireless module
// and radio, for testing the Mac side against the real keyboard code. One keyboard per process.
#pragma once
#include <stdbool.h>
#include <stdint.h>

typedef void (*klsim_uplink_fn)(void *context, uint8_t reserved);

/// link: 0 for 2.4G, 1..3 for Bluetooth. uplink: every reserved byte the Mac would see.
void     klsim_start(int link, unsigned seed, klsim_uplink_fn uplink, void *context);
/// Runs the keyboard until its clock reads `ms`.
void     klsim_run_until(uint32_t ms);
uint32_t klsim_now(void);
/// The Mac writes the LED output report.
void     klsim_host_led(uint8_t value);
/// Moves the keyboard to another link: 0 for 2.4G, 1..3 for Bluetooth.
void     klsim_set_link(int link);
/// Uplink reports lost, per thousand.
void     klsim_set_uplink_loss(int per_mille);
/// The keyboard's radio link: off is a keyboard asleep or out of reach.
void     klsim_set_connected(bool connected);
bool     klsim_session_open(void);
int      klsim_bootloader_jumps(void);
uint8_t  klsim_keymap(int offset);
void     klsim_set_keymap(int offset, uint8_t value);
uint8_t  klsim_macro(int offset);
void     klsim_set_macro(int offset, uint8_t value);
int      klsim_keymap_size(void);
int      klsim_macro_size(void);
