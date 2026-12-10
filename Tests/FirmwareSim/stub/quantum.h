#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include <stddef.h>
#define MATRIX_ROWS 6
#define MATRIX_COLS 17
uint32_t timer_read32(void);
static inline uint32_t timer_elapsed32(uint32_t t) { return timer_read32() - t; }
uint32_t matrix_get_row(uint8_t row);
typedef struct { volatile uint32_t CSR; } RCC_TypeDef;
typedef struct { volatile uint32_t KR, PR, RLR, SR; } IWDG_TypeDef;
extern RCC_TypeDef sim_rcc;
extern IWDG_TypeDef sim_iwdg;
#define RCC (&sim_rcc)
#define IWDG (&sim_iwdg)
#define RCC_CSR_RMVF (1u << 24)
#define RCC_CSR_PORRSTF (1u << 27)
#define RCC_CSR_IWDGRSTF (1u << 29)
