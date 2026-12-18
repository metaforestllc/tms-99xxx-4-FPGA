	IDT	'T99LOCK'
* The 99115A's CPU ID and the Macrostore lock (decision 82, spec §6.9,
* §6.10, §10.1), RTL only. LREX enters START again with WP >0100, so
* START checks a marker at >01FC.
* Pass 1 (990/10A after hard reset):
*  - CPU ID >0002 in >1FC0 bits 0-3;
*  - the load port writes Macrostore >0100 and reads it back;
*  - SBO 3 at >7F40 sets the lock: bit 3 reads 1 and SBZ 3 leaves it;
*    the mapper and MID bits around it are unaffected;
*  - a load-port write now leaves the word, but still steps the address;
*  - code 4 chosen (which resets the pending setup bits, not the lock);
*    LREX.
* Pass 2 (99115A): CPU ID >0003; the lock is still set (a restart keeps
* it); a load-port write is still dropped.
* ROMRAM
* DUMP >0200 16
* EXPECT >0200 >0002	pass 1: CPU ID of the 10A
* EXPECT >0202 >1234	load port write and read
* EXPECT >0204 >000C	lock set, mapper bits as written (>0004)
* EXPECT >0206 >000C	SBZ 3 leaves the lock
* EXPECT >0208 >1234	locked: the write was dropped
* EXPECT >020A >0102	the address still stepped
* EXPECT >020C >0008	code 4 chosen: setup bits reset, lock kept
* EXPECT >0210 >0003	pass 2: CPU ID of the 99115A
* EXPECT >0212 >0008	the lock over the restart
* EXPECT >0214 >1234	still locked
* EXPECT >0216 >5555
	COPY	../core/regs.inc
	AORG	>FC00
START	MOV	@>01FC,R1
	CI	R1,>D001
	JEQ	PASS2
* pass 1: 990/10A
	LI	R12,>1FC0
	STCR	R1,0
	ANDI	R1,>000F
	MOV	R1,@>0200
	LI	R1,>0100
	LI	R2,>1234
	BL	@PUT
	BL	@GET
	MOV	R3,@>0202
	LI	R12,>7F40
	LI	R1,>0400		mapper none (pending)
	LDCR	R1,3
	SBO	3			the lock
	STCR	@>0204,0
	SBZ	3
	STCR	@>0206,0
	LI	R1,>0100
	LI	R2,>5678
	BL	@PUT
	LI	R12,>7F00
	STCR	@>020A,0
	BL	@GET
	MOV	R3,@>0208
	LI	R12,>7FFA		the personality field
	LI	R1,>0400		code 4: 99115A
	LDCR	R1,3
	LI	R12,>7F40
	STCR	@>020C,0
	LI	R1,>D001
	MOV	R1,@>01FC
	LREX
* pass 2: 99115A
PASS2	LI	R12,>1FC0
	STCR	R1,0
	ANDI	R1,>000F
	MOV	R1,@>0210
	LI	R12,>7F40
	STCR	@>0212,0
	LI	R1,>0100
	LI	R2,>9ABC
	BL	@PUT
	BL	@GET
	MOV	R3,@>0214
	LI	R1,>5555
	MOV	R1,@>0216
	LIMI	0
	IDLE
* PUT: R2 to Macrostore R1 through the load port
PUT	LI	R12,>7F00
	LDCR	R1,0
	LI	R12,>7F20
	LDCR	R2,0
	B	*R11
* GET: R3 from Macrostore R1
GET	LI	R12,>7F00
	LDCR	R1,0
	LI	R12,>7F20
	STCR	R3,0
	B	*R11
	AORG	>FFFC
	DATA	>0100,START
	END
