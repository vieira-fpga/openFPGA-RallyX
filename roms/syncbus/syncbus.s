; syncbus.s - NVC285 sync bus controller test, as a Rally-X program ROM
;
; The 285 holds the Z80 for one T-state when a read of $8000-$FFFF lands its
; T2 in a video T-state. ROM reads never wait. This ROM times the same loop
; twice per frame, once reading work RAM and once reading ROM, and shows how
; many times each ran between two frame interrupts:
;
;	ld a,(hl)	; 7 T-states, +1 when HL is $8000 or above
;	inc de		; 6
;	bit 0,c		; 8
;	jr z,loop	; 12
;
; 33 T-states with HL in ROM. With HL in RAM the loop settles on 34 within one
; pass, whatever the starting phase: 33 is odd, so a pass without a wait moves
; the read onto a video T-state, and a pass with one keeps it there. A frame
; is 50688 T-states, so the RAM count comes out about 3% below the ROM count.
; Without the 285 the two counts are equal.
;
; Build: python tools/build_test_rom.py --rom syncbus

	.module	syncbus
	.area	ROM (ABS)

; Rally-X hardware, from src/fpga/rtl/fpga_nrx.v and nrx_video.v.
VRAM_CODE	= 0x8000	; tile codes: panel $8000-$83FF, playfield $8400-$87FF
VRAM_ATTR	= 0x8800	; attributes, the same layout 2 KB up
PLAY_CODE	= 0x8400
ATTR_OFFSET	= 0x0800
RADAR		= 0xA000	; sprite and radar dot positions, $A000-$A00F (write)
IN0		= 0xA000	; player 1 controls, active low (read)
SOUND		= 0xA100	; WSG registers, $A100-$A11F
HSCROLL		= 0xA130
VSCROLL		= 0xA140
INTENABLE	= 0xA181
BLANK		= 0x40		; the character ROM's space
; Attribute bit 6 set draws a tile upright, which is how the game writes its
; own text. Clear, the tile is mirrored left to right.
UPRIGHT		= 0x40
DEFAULT_ATTR	= UPRIGHT+0x21	; palette line $21, drawn in front of sprites

; Work RAM, $9800-$9FFF. sim/vhdl/tb_t80_syncbus.vhd reads the two counts
; from these addresses.
count_ram	= 0x9800	; loop passes per frame reading RAM, little-endian
count_rom	= 0x9802	; and reading ROM
cursor		= 0x9804
attr		= 0x9806
lastin		= 0x9807
STACK		= 0xA000

ROW_TITLE	= 0
ROW_RAM		= 3
ROW_ROM		= 4
ROW_DIFF	= 5

	.org	0x0000
	jp	start

; IM 1 frame interrupt. Re-arms the board's interrupt latch and bumps C, which
; is how the measuring loop learns a frame has passed. C is the main program's
; register on purpose.
	.org	0x0038
	push	af
	xor	a
	ld	(INTENABLE),a	; clears the latched interrupt
	inc	a
	ld	(INTENABLE),a
	inc	c
	pop	af
	ei
	ret

start:	di
	im	1
	ld	sp,#STACK

	; Quiet the board: interrupts and sound off, sprites and radar dots
	; parked, the playfield scrolled so tile column 0 is at the left edge.
	xor	a
	ld	(INTENABLE),a
	ld	hl,#SOUND
	ld	b,#0x20
1$:	ld	(hl),a
	inc	hl
	djnz	1$
	ld	hl,#RADAR
	ld	b,#0x10
2$:	ld	(hl),a
	inc	hl
	djnz	2$
	ld	(VSCROLL),a
	inc	a
	ld	(HSCROLL),a

	ld	hl,#VRAM_CODE
	ld	de,#VRAM_CODE+1
	ld	bc,#0x07ff
	ld	(hl),#BLANK
	ldir
	ld	a,#DEFAULT_ATTR
	ld	(attr),a
	call	paint
	ld	a,(IN0)
	or	#0x01		; bit 0 is not a control
	ld	(lastin),a

	ld	de,#ROW_TITLE*256+1
	call	locate
	ld	hl,#msg_title
	call	puts
	ld	de,#ROW_RAM*256+1
	call	locate
	ld	hl,#msg_ram
	call	puts
	ld	de,#ROW_ROM*256+1
	call	locate
	ld	hl,#msg_rom
	call	puts
	ld	de,#ROW_DIFF*256+1
	call	locate
	ld	hl,#msg_diff
	call	puts

	ld	a,#1
	ld	(INTENABLE),a

main:	ld	hl,#count_ram	; any address from $8000 up goes through the 285
	call	measure
	ld	(count_ram),de
	ld	hl,#0x0000	; ROM
	call	measure
	ld	(count_rom),de

	ld	de,#ROW_RAM*256+12
	call	locate
	ld	hl,(count_ram)
	call	phex4
	ld	de,#ROW_ROM*256+12
	call	locate
	ld	hl,(count_rom)
	call	phex4
	ld	de,#ROW_DIFF*256+12
	call	locate
	ld	hl,(count_rom)
	ld	de,(count_ram)
	or	a
	sbc	hl,de
	call	phex4
	call	poll
	jr	main

; Counts passes of the timed loop, reading (hl), from one frame interrupt to
; the next. Returns the count in de.
measure:
	ei
	halt			; wait for a frame to start
	ld	c,#0
	ld	de,#0
1$:	ld	a,(hl)
	inc	de
	bit	0,c
	jr	z,1$
	ret

; Moves the cursor to row d, column e of the playfield.
locate:	push	af
	push	hl
	ld	a,d
	add	a,#2
	ld	l,a
	ld	h,#0
	add	hl,hl
	add	hl,hl
	add	hl,hl
	add	hl,hl
	add	hl,hl		; row * 32 leaves the low five bits clear
	ld	a,l
	or	e
	ld	l,a
	ld	a,h
	add	a,#>PLAY_CODE
	ld	h,a
	ld	(cursor),hl
	pop	hl
	pop	af
	ret

; Prints the ASCII character in a at the cursor, in the current colour.
putc:	push	af
	push	de
	push	hl
	call	glyph
	ld	hl,(cursor)
	ld	(hl),a
	ld	de,#ATTR_OFFSET
	add	hl,de
	ld	a,(attr)
	ld	(hl),a
	ld	hl,(cursor)
	inc	hl
	ld	(cursor),hl
	pop	hl
	pop	de
	pop	af
	ret

; ASCII to tile code. The character ROM has upper case and digits at their
; ASCII codes, and its space at $40.
glyph:	cp	#0x20		; ' '
	ret	nz
	ld	a,#BLANK
	ret

; Prints the '$'-terminated string at hl.
puts:	ld	a,(hl)
	cp	#0x24		; '$'
	ret	z
	call	putc
	inc	hl
	jr	puts

; Prints hl as four hex digits.
phex4:	ld	a,h
	call	phex2
	ld	a,l
phex2:	push	af
	rrca
	rrca
	rrca
	rrca
	call	phex1
	pop	af
phex1:	push	af
	and	#0x0f
	cp	#10
	jr	c,1$
	add	a,#7		; 'A'-'9'-1
1$:	add	a,#0x30		; '0'
	call	putc
	pop	af
	ret

; Steps the text colour when a control is pressed.
poll:	ld	a,(IN0)
	or	#0x01		; bit 0 is not a control
	ld	hl,#lastin
	cp	(hl)
	ret	z		; no change
	ld	(hl),a
	inc	a		; $FF, nothing held, becomes 0
	ret	z		; a release
	ld	hl,#attr
	ld	a,(hl)
	inc	a
	and	#0x3f		; the palette line; bit 7 would flip the tile vertically
	or	#UPRIGHT
	ld	(hl),a
				; falls through to paint

; Sets every attribute to the current colour.
paint:	ld	a,(attr)
	ld	hl,#VRAM_ATTR
	ld	de,#VRAM_ATTR+1
	ld	bc,#0x07ff
	ld	(hl),a
	ldir
	ret

msg_title:	.ascii	"SYNC BUS TEST   NVC285$"
msg_ram:	.ascii	"RAM LOOP$"
msg_rom:	.ascii	"ROM LOOP$"
msg_diff:	.ascii	"DIFFERENCE$"
