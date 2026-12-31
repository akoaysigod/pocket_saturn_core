// Host regression for the COMREG event queue. No MCU image needed.
// From the repository root, run both with and without -DRT_EDGE.
// cc -std=c11 -O2 -Wno-int-to-pointer-cast -Isrc/fw/cdb tools/test_smpc_comreg.c src/fw/cdb/smpc_rt.c -o /tmp/test_smpc_comreg
#ifdef NDEBUG
#error This test requires assertions.
#endif
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include "hw.h"

static volatile uint32_t ports[64];
#undef IO
#define IO(offset) ports[(offset) / 4]
#include "smpc_world.c"

const uint16_t mcu_rom_010[16] = {0};
void mcu_exec(void) { abort(); }
void cd_restart_entry(void) { abort(); }

// Mirror SMPC_FW's last two writes. A write stamped e - 1 is visible at e.
static void write_at(uint32_t e, uint8_t value)
{
	S_COM2 = ((uint32_t)value << 24) | ((S_COM2 >> 8) & 0xFF0000) | ((S_EVT >> 15) & 0x3FFF);
	S_EVT = ((S_EVT + (1u << 29)) & (3u << 29)) | (((e - 1) & 0x3FFF) << 15) | (1u << 14);
	S_TIME = e + 8;
}

int main(void)
{
	// Queue three commands while the MCU is behind. Deliver them through
	// the actual CYC[3] handshake. Leave time for each acknowledgement.
	for (unsigned split = 1; split <= 2; split++) {
		S_EVT = 1u << 14;
		S_TIME = S_COM2 = 0;
		smpc_init();
		P.INTC[1] |= 1;
		for (unsigned i = 1; i <= 3; i++) {
			write_at(17 + 136 * (i - 1), i);
			if (i == split || i == 3) refresh();
		}
		for (unsigned i = 1; i <= 3; i++) {
			uint32_t e = 17 + 136 * (i - 1);
			periph_to(e - 1);
			assert(w_ireg(7, e - 1) == i - 1 && w_ireg(7, e) == i);
			assert(!P.comreg_int && !P.comreg_pend);
			periph_to(e);
			assert(P.comreg_int && !P.comreg_pend);
			periph_to(e + 4);
			assert(!P.comreg_int && !P.comreg_pend);
		}
		assert(!w_comreg_next());
	}
	puts("PASS three COMREG writes with refresh after one or two writes");
	return 0;
}
