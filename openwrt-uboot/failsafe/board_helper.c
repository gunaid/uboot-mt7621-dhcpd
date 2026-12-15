// SPDX-License-Identifier: GPL-2.0
/*
 * ZR-2660 compatibility helpers for the failsafe Web UI.
 */

#include <command.h>
#include <stdio.h>
#include <vsprintf.h>
#include <linux/string.h>
#include <linux/kernel.h>
#include <asm/gpio.h>
#include <mtd.h>
#include <linux/mtd/mtd.h>
#include <linux/err.h>
#include <failsafe/fw_type.h>
#include "../board/mediatek/common/boot_helper.h"
#include "../board/mediatek/common/mtd_helper.h"

int boot_image_from_mem(ulong data_load_addr, size_t image_size,
			ulong load_fallback)
{
	char cmd[64];

	(void)image_size;
	(void)load_fallback;

	snprintf(cmd, sizeof(cmd), "bootm %lx", data_load_addr);
	return run_command(cmd, 0);
}

int boot_from_mem(ulong data_load_addr)
{
	char cmd[64];

	snprintf(cmd, sizeof(cmd), "bootm %lx", data_load_addr);
	return run_command(cmd, 0);
}

const char *mtd_layout_spi_nand_replace(const char *str, char *buf,
					size_t bufsz)
{
	if (!str)
		return NULL;
	if (!buf || !bufsz)
		return str;

	snprintf(buf, bufsz, "%s", str);
	return buf;
}

static int do_mtkboardboot(struct cmd_tbl *cmdtp, int flag, int argc,
			   char *const argv[])
{
	return run_command("run bootcmd", 0);
}

U_BOOT_CMD(mtkboardboot, 1, 0, do_mtkboardboot,
	   "Boot the installed firmware via the configured bootcmd", "");

static int failsafe_button_pressed(void)
{
	static const unsigned int buttons[] = { 16, 18 };
	unsigned int i;

	for (i = 0; i < ARRAY_SIZE(buttons); i++) {
		gpio_request(buttons[i], "failsafe");
		gpio_direction_input(buttons[i]);
		if (gpio_get_value(buttons[i]) == 0)
			return buttons[i];
	}

	return -1;
}

static int do_failsafe_check(struct cmd_tbl *cmdtp, int flag, int argc,
			     char *const argv[])
{
	int pin = failsafe_button_pressed();

	if (pin < 0)
		return 0;

	printf("Recovery button (GPIO%d) pressed, starting Web failsafe...\n",
	       pin);
	return run_command("httpd", 0);
}

U_BOOT_CMD(failsafe_check, 1, 0, do_failsafe_check,
	   "Check recovery buttons and start the Web failsafe", "");

int mtd_update_partition(const char *name, const void *data, size_t size,
			 bool verify)
{
	struct erase_info instr;
	struct mtd_info *mtd;
	size_t written;
	int ret;

	(void)verify;

	mtd = get_mtd_device_nm(name);
	if (IS_ERR(mtd))
		return PTR_ERR(mtd);
	if (size > mtd->size)
		return -ENOSPC;

	memset(&instr, 0, sizeof(instr));
	instr.addr = 0;
	instr.len = mtd->size;

	ret = mtd_erase(mtd, &instr);
	if (ret)
		return ret;

	ret = mtd_write(mtd, 0, size, &written, data);
	if (ret)
		return ret;

	return written == size ? 0 : -EIO;
}

int failsafe_validate_image(const void *data, size_t size, failsafe_fw_t fw)
{
	(void)data;
	(void)size;
	(void)fw;
	return 0;
}

int failsafe_write_image(const void *data, size_t size, failsafe_fw_t fw)
{
	switch (fw) {
	case FW_TYPE_FIP:
	case FW_TYPE_BL2:
		return mtd_update_partition("u-boot", data, size, true);
	case FW_TYPE_FW:
		return mtd_update_partition("firmware", data, size, true);
	case FW_TYPE_FACTORY:
		return mtd_update_partition("factory", data, size, true);
	case FW_TYPE_INITRD:
		return 0;
	default:
		return -ENOSYS;
	}
}
