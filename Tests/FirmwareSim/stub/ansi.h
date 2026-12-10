#pragma once
#include "quantum.h"
#define RF_CONNECT 3
#define CMD_24G_SUSPEND 0xF4
#define CMD_RPT_BYTE_KB 0xE1
#define CMD_RF_STS_SYSC 0xC9
#define LINK_RF_24 0
#define LINK_BT_1 1
#define LINK_BT_2 2
#define LINK_BT_3 3
#define LINK_USB 4
#define SLEEP_TIME_DELAY (uint16_t)(100 * 360)
typedef struct { uint8_t link_mode, rf_channel, ble_channel, rf_state, rf_charge, rf_led, rf_baterry, sys_sw_state; } DEV_INFO_STRUCT;
typedef struct { uint8_t default_brightness_flag, ee_side_mode, ee_side_light, ee_side_speed, ee_side_rgb, ee_side_colour, sleep_enable, retain2; } user_config_t;
