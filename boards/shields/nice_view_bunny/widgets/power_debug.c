/*
 * Debug only (CONFIG_NICE_VIEW_BUNNY_POWER_DEBUG): log the external power
 * rail state every few seconds and force it on once, ten seconds after boot.
 * SPDX-License-Identifier: MIT
 */

#include <zephyr/kernel.h>
#include <zephyr/device.h>
#include <zephyr/init.h>
#include <zephyr/logging/log.h>
#include <drivers/ext_power.h>

LOG_MODULE_DECLARE(zmk, CONFIG_ZMK_LOG_LEVEL);

static const struct device *const ep = DEVICE_DT_GET(DT_INST(0, zmk_ext_power_generic));
static int ticks;

static void power_debug_work_cb(struct k_work *work);
static K_WORK_DELAYABLE_DEFINE(power_debug_work, power_debug_work_cb);

static void power_debug_work_cb(struct k_work *work) {
    ticks++;
    LOG_WRN("POWERDBG t=%ds ready=%d ext_power=%d", ticks * 2, device_is_ready(ep),
            device_is_ready(ep) ? ext_power_get(ep) : -1);
    if (ticks == 5 && device_is_ready(ep)) {
        int rc = ext_power_enable(ep);
        LOG_WRN("POWERDBG forced ext_power on, rc=%d, now=%d", rc, ext_power_get(ep));
    }
    if (ticks < 30) {
        k_work_schedule(&power_debug_work, K_SECONDS(2));
    }
}

static int power_debug_init(void) {
    k_work_schedule(&power_debug_work, K_SECONDS(2));
    return 0;
}

SYS_INIT(power_debug_init, APPLICATION, 99);
