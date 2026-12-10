// Keyloom link, see keyloom.c.
#pragma once

#include <stdbool.h>
#include <stdint.h>

void kl_watchdog(void);                          // start of housekeeping_task_kb
void kl_crumb(uint8_t where);                    // breadcrumb kept across a watchdog reset
void kl_task(void);                              // housekeeping_task_kb
void kl_note_rx(const uint8_t *buf, uint8_t len); // every frame from the wireless module that passed its checks
bool kl_led_frozen(void);                        // true while the host LED byte carries Keyloom data
