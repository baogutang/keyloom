// Key debounce as the factory 1.0.5 firmware does it (read back from a Kick75's flash and disassembled):
// a key change is taken at once, then that key ignores any further change for the next 50 matrix scans.
// The published 1.0.6 source sets "debounce": 0 with no such code, which makes keys chatter.
#include "debounce.h"

#define DEBOUNCE_V105_LOCKOUT_SCANS 50

static uint8_t lockout[MATRIX_ROWS * MATRIX_COLS];

void debounce_init(uint8_t num_rows) {
    for (uint16_t i = 0; i < sizeof(lockout); i++) {
        lockout[i] = 0;
    }
}

bool debounce(matrix_row_t raw[], matrix_row_t cooked[], uint8_t num_rows, bool changed) {
    bool    cooked_changed = false;
    uint8_t k              = 0;
    for (uint8_t row = 0; row < num_rows; row++) {
        matrix_row_t diff = raw[row] ^ cooked[row];
        for (uint8_t col = 0; col < MATRIX_COLS; col++, k++) {
            matrix_row_t mask = (matrix_row_t)1 << col;
            if (lockout[k]) {
                lockout[k]--;
            } else if (diff & mask) {
                lockout[k] = DEBOUNCE_V105_LOCKOUT_SCANS;
                cooked[row] ^= mask;
                cooked_changed = true;
            }
        }
    }
    return cooked_changed;
}

void debounce_free(void) {}
