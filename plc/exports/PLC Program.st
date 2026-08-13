PROGRAM PLC_PRG
VAR
	tank_level : REAL := 50.0;
	tank_inflow : REAL := 0.0;
	tank_outflow : REAL := 2.0;
	setpoint : REAL := 60.0;
	pid_output : REAL := 0.0;
	pump_on : BOOL := FALSE;
	pid : PID;
	pid_kp : REAL := 1.0;
	pid_tn : REAL := 5.0;
	pid_tv : REAL := 0.0;
	pid_limited : BOOL := FALSE;
	
	(* ===== MODBUS INTERFACE (scaled x10) ===== *)
	mb_tank_level : WORD := 0;      (* tank level x10, e.g. 600 = 60.0% *)
	mb_setpoint : WORD := 600;      (* setpoint x10, written by SCADA *)
	mb_pump_flow : WORD := 0;       (* pump output x10 *)
END_VAR

(* Retrieves Modbus Setpoint from ModBus comm *)
setpoint := WORD_TO_REAL(mb_setpoint) / 10.0;

(* ===== TANK LEVEL DYNAMICS ===== *)
(* Update tank level based on net inflow *)
tank_level := tank_level + (tank_inflow - tank_outflow) * 0.01;

pid(
	ACTUAL := tank_level,
	SET_POINT := setpoint,
	KP := pid_kp,
	TN := pid_tn,
	TV := pid_tv,
	Y_OFFSET := 0.0,
	Y_MIN := 0.0,
	Y_MAX := 10.0,
	MANUAL := FALSE,
	RESET := FALSE,
	Y => pid_output,
	LIMITS_ACTIVE => pid_limited
);

(* Set tank inflow(pump) to whatever the PID commmands *)
tank_inflow := pid_output;

(* Deteremines of pump is on or not <0.5 *)
pump_on := tank_inflow >= 0.5;

(* Updates ModBus points *)
mb_tank_level := REAL_TO_WORD(tank_level * 10.0);
mb_pump_flow := REAL_TO_WORD(tank_inflow * 10.0);
