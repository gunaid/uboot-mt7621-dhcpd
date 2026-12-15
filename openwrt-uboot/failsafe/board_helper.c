// SPDX-License-Identifier: GPL-2.0
/*
 * ZR-2660 compatibility helpers for the failsafe Web UI.
 */

#include <command.h>
#include <stdio.h>
#include <vsprintf.h>
#include <linux/string.h>
#include "../board/mediatek/common/boot_helper.h"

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
