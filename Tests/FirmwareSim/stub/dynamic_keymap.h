#pragma once
uint8_t  dynamic_keymap_get_layer_count(void);
void     dynamic_keymap_get_buffer(uint16_t offset, uint16_t size, uint8_t *data);
uint8_t  dynamic_keymap_macro_get_count(void);
uint16_t dynamic_keymap_macro_get_buffer_size(void);
void     dynamic_keymap_macro_get_buffer(uint16_t offset, uint16_t size, uint8_t *data);
