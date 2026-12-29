#pragma once
#include <zephyr/kernel.h>
struct reading { int mv, ma, mw, alert, shunt, error; };
struct reading ina_reading(void);
int ina_shunt(int mohm);
int motor_cmd(const char *op, int value);
int motor_status(int *duty, int *fault);
void motor_sample(int mv, int error);
int voltage_save(int packed);
int voltage_setting(void);
int guard_save(int packed, int start);
int guard_status(int *mv, int *start, int *ms, int *elapsed, bool *resuming);
int motor_save(int packed);
int motor_settings(int *saved, int *speed, int *local);
extern atomic_t direction_flash;
bool motor_debug(void);
int motor_green_period(void);
void radio_toggle(void);
bool radio_active(void);
int debug_audio(int level);
extern atomic_t feedback, updating, radio_error, radio_flash;
