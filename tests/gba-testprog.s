@ gba-testprog.s - the core's Game Boy Advance test program, of this
@ repository's own, so the tests need no game of anyone's. tests/make-gba-testprog.py
@ assembles it (GNU as for ARM, binutils-arm-none-eabi) and writes the
@ cartridge header's checksum.
@
@ It runs in ARM state with no interrupts and no BIOS call, so it runs the
@ same on mGBA's own BIOS and on the console's. Once a frame, at the start of
@ the vertical blank (VCOUNT reaching 160), it:
@
@   - reads the ten buttons (KEYINPUT, inverted: a bit is set while held) into
@     IWRAM 0x03000000 (now, 16 bits) and 0x03000002 (every button pressed so
@     far): A 0, B 1, Select 2, Start 3, Right 4, Left 5, Up 6, Down 7, R 8, L 9;
@   - counts frames at 0x03000004 (32 bits);
@   - writes those buttons and the frame count's low byte to the cartridge's
@     battery-backed SRAM at 0x0E000000;
@   - turns the picture off (forced blank, DISPCNT bit 7) while Select is
@     held;
@   - fills the screen (mode 3) with a colour made from the frame count and
@     the buttons, and sets the pitch of a square wave on sound channel 1 from
@     the buttons.
@
@ At power-on it adds one to the SRAM byte at 0x0E000010 and copies it to
@ 0x03000008: how many times the cartridge was started, which shows whether
@ saved data was loaded.
@
@ Assembled with --defsym NOPAD=1 it never reads the buttons: every frame is
@ a lag frame. With --defsym TILT=1 its header carries the game code KYGE,
@ which mGBA's table of cartridges gives a tilt sensor (as Yoshi's Universal
@ Gravitation has); it then reads the sensor every frame into 0x0300000A (X)
@ and 0x0300000C (Y), 12 bits each, and leaves the SRAM alone (that
@ cartridge's sensor sits where SRAM would). With --defsym RUMBLE=1 its game
@ code is RZWE, which mGBA's table gives a rumble motor (as WarioWare:
@ Twisted! has, on the cartridge's I/O port); the motor then runs while A is
@ held.
@
@ SPDX-License-Identifier: MIT

	.ifndef NOPAD
	.set NOPAD, 0
	.endif
	.ifndef TILT
	.set TILT, 0
	.endif
	.ifndef RUMBLE
	.set RUMBLE, 0
	.endif

	.arm
	.section .text
	.global _start
_start:
	b main
	@ 0x04: the logo the console's BIOS checks; left empty here (mGBA's own
	@ BIOS does not check it). make-gba-testprog.py can copy one in.
	.fill 156, 1, 0
	@ 0xA0: title, game code, maker, the fixed 0x96, unit, device, reserved,
	@ version, header checksum (make-gba-testprog.py), reserved
	.ascii "CHIMERATEST "
	.if TILT
	.ascii "KYGE"
	.elseif RUMBLE
	.ascii "RZWE"
	.else
	.ascii "CMGT"
	.endif
	.ascii "01"
	.byte 0x96, 0, 0
	.fill 7, 1, 0
	.byte 0
	.byte 0
	.byte 0, 0

main:
	ldr r12, =0x04000000          @ the I/O registers
	ldr r11, =0x03000000          @ the results
	mov r0, #0
	str r0, [r11]
	str r0, [r11, #4]
	str r0, [r11, #8]
	str r0, [r11, #12]

	.if TILT == 0
	@ one start more, counted in the cartridge's memory
	ldr r1, =0x0E000010
	ldrb r2, [r1]
	add r2, r2, #1
	and r2, r2, #0xFF
	strb r2, [r1]
	strb r2, [r11, #8]
	.endif

	.if RUMBLE
	@ the cartridge's I/O port: readable, pin 3 (the motor) an output
	ldr r1, =0x080000C4
	mov r0, #1
	strh r0, [r1, #4]
	mov r0, #8
	strh r0, [r1, #2]
	.endif

	@ the picture: mode 3, background 2
	ldr r0, =0x0403
	strh r0, [r12]
	@ the sound: on, channel 1 at full volume on both sides, a square wave
	mov r0, #0x80
	strh r0, [r12, #0x84]
	ldr r0, =0x1177
	strh r0, [r12, #0x80]
	mov r0, #2
	strh r0, [r12, #0x82]
	ldr r0, =0xF080
	strh r0, [r12, #0x62]
	ldr r0, =0x8400
	strh r0, [r12, #0x64]

frame:
	@ to the end of this vertical blank, then to the start of the next
1:	ldrh r0, [r12, #6]
	cmp r0, #160
	bge 1b
2:	ldrh r0, [r12, #6]
	cmp r0, #160
	blt 2b

	ldr r0, [r11, #4]
	add r0, r0, #1
	str r0, [r11, #4]

	mov r1, #0
	.if NOPAD == 0
	add r2, r12, #0x100
	ldrh r1, [r2, #0x30]          @ KEYINPUT, 0x04000130
	mvn r1, r1
	ldr r3, =0x3FF
	and r1, r1, r3
	.endif
	strh r1, [r11]
	ldrh r2, [r11, #2]
	orr r2, r2, r1
	strh r2, [r11, #2]

	.if TILT == 0
	ldr r3, =0x0E000000
	strb r1, [r3]
	strb r2, [r3, #1]
	ldrb r4, [r11, #4]
	strb r4, [r3, #2]
	.else
	@ the tilt sensor: 0x55 then 0xAA starts a reading; X at 8200 (low) and
	@ 8300 (high, bit 7 says ready), Y at 8400 and 8500
	ldr r3, =0x0E008000
	mov r4, #0x55
	strb r4, [r3]
	add r3, r3, #0x100
	mov r4, #0xAA
	strb r4, [r3]
	add r3, r3, #0x100
	ldrb r4, [r3]
	add r3, r3, #0x100
	ldrb r5, [r3]
	and r5, r5, #0x0F
	orr r4, r4, r5, lsl #8
	strh r4, [r11, #10]
	add r3, r3, #0x100
	ldrb r4, [r3]
	add r3, r3, #0x100
	ldrb r5, [r3]
	and r5, r5, #0x0F
	orr r4, r4, r5, lsl #8
	strh r4, [r11, #12]
	.endif

	.if RUMBLE
	@ the motor runs while A is held
	ldr r3, =0x080000C4
	and r0, r1, #1
	mov r0, r0, lsl #3
	strh r0, [r3]
	.endif

	@ Select held: the picture off
	tst r1, #4
	ldrne r0, =0x0483
	ldreq r0, =0x0403
	strh r0, [r12]

	@ the pitch: from the buttons
	mov r0, r1, lsl #1
	add r0, r0, #0x400
	ldr r3, =0x7FF
	and r0, r0, r3
	strh r0, [r12, #0x64]

	@ the top 20 lines of the screen, of one colour: the frame count times
	@ 0x21, the buttons over it (the whole screen would take most of a
	@ frame from the cartridge's slow memory)
	ldr r0, [r11, #4]
	mov r4, #0x21
	mul r5, r0, r4
	eor r5, r5, r1, lsl #5
	ldr r3, =0xFFFF
	and r5, r5, r3
	orr r5, r5, r5, lsl #16
	ldr r3, =0x06000000
	ldr r4, =0x06000000 + 240 * 20 * 2
3:	str r5, [r3], #4
	cmp r3, r4
	blt 3b
	b frame

	.pool
	@ mGBA looks for this text to know the cartridge has SRAM
	.ascii "SRAM_V113"
	.balign 4
