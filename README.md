# Water Tank PID — CODESYS + Ignition SCADA

Closed-loop level control on a soft PLC, with a duty/standby pump pair and an operator
interface built in Ignition Perspective. A PID loop in CODESYS regulates pump demand to
hold a water tank at an operator-entered setpoint; the loop publishes over Modbus TCP
and Ignition renders and commands it.

![Ignition Perspective](https://img.shields.io/badge/Ignition-8.3.8%20Perspective-blue)
![CODESYS](https://img.shields.io/badge/CODESYS-Control%20Win%20V3-orange)
![Modbus TCP](https://img.shields.io/badge/protocol-Modbus%20TCP-lightgrey)
![IEC 61131-3](https://img.shields.io/badge/IEC%2061131--3-Structured%20Text-green)

![The operator screen](docs/images/hmi-overview.png)

---

## Overview

A small but complete control system, built end to end rather than as a single layer:

- **Control** — a PID loop on a cyclic task, running on the CODESYS Control Win V3 soft
  runtime, producing a single pump demand.
- **Redundancy** — two pumps in duty/standby, with automatic failover when the lead
  faults. The control loop is unaware of which pump is delivering.
- **Transport** — the PLC acts as a Modbus TCP server on port 502; Ignition is the
  client.
- **Interface** — a single Perspective screen: tank level, per-pump status and flow, a
  writable setpoint, a level alarm strip, and a popup for injecting pump faults so
  failover can be demonstrated live.

The point of the project is the seam between the layers. Anyone can draw a tank; the
work is deciding what belongs in the PLC, what belongs in the HMI, what the contract
between them looks like, and what happens when a piece of equipment fails.

## Architecture

```mermaid
flowchart LR
    subgraph PLC["CODESYS Control Win V3"]
        LOOP["PID<br/>single demand"]
        SET["FB_PumpSet<br/>lead / failover"]
        PUMPS["FB_Pump ×2"]
        TANK["FB_Tank"]
        LOOP --> SET --> PUMPS --> TANK
        TANK -->|level| LOOP
    end

    subgraph GW["Ignition Gateway 8.3.8"]
        MB["Modbus TCP client"]
        TAGS["[default]<br/>tag provider"]
        MB <--> TAGS
    end

    HMI["Perspective<br/>Main + PopupTester"]

    PLC <-->|"Modbus TCP :502"| MB
    TAGS <-->|"read + write"| HMI
```

The arrows are bidirectional for a reason. The setpoint and the two fault-injection bits
travel back down the same path the measurements came up, which is what makes this a
control interface rather than a dashboard.

## Program structure

`PLC_PRG` holds no process logic. It unscales the Modbus setpoint, calls the blocks in a
fixed order, and writes the outputs back. Everything else lives in function blocks:

| POU | Responsibility |
|---|---|
| `PLC_PRG` | Modbus scaling in and out, block call order, register writes |
| `FB_Tank` | Plant simulation — integrates `level` from (`inflow` − `outflow`), clamps to 0…`tank_capacity` |
| `FB_Pump` | One pump. In: `enable`, `demand`, `fault_sim`. Out: `flow`, `running`, `faulted`, `runtime_sec`, `runtime_hrs` |
| `FB_PumpSet` | Supervisor owning two `FB_Pump` instances. Lead designation, failover, flow summation, status reporting |

The call order in `PLC_PRG` is `pump_set` → `tank1` → `pid`: the pump set converts last
scan's demand into flow, the tank integrates that flow into a new level, and the PID
reads that level to produce the demand the pump set will use next scan.

Two decisions in the split are worth calling out.

`FB_Pump` knows nothing about the other pump, or about being the lead. All coordination
lives in `FB_PumpSet`. That's what keeps `FB_Pump` reusable — dropping a third pump into
the set is a change to the supervisor, not to the pump.

`FB_Tank` is deliberately separated from the control logic rather than folded into
`PLC_PRG`. On real hardware it would simply be deleted and `tank_level` mapped to a
physical analog input. Nothing else in the program would change.

## Redundancy strategy

`active_lead` is an `INT` naming the duty pump, initialised to 1. Each scan the
supervisor enables the lead and disables the other:

```iecst
IF active_lead = 1 THEN
    pump1.enable := enable;
    pump2.enable := FALSE;
ELSE
    pump1.enable := FALSE;
    pump2.enable := enable;
END_IF
```

Both instances are then called unconditionally, with the same `demand` passed to each.
Delivery is gated inside `FB_Pump`, which zeroes its own `flow` whenever it is not
enabled — so the standby is called, timed and reporting every scan, but contributes
nothing to `total_flow`.

Failover is a single guarded swap:

```iecst
IF active_lead = 1 AND pump1_faulted AND NOT pump2_faulted THEN
    active_lead := 2;
ELSIF active_lead = 2 AND pump2_faulted AND NOT pump1_faulted THEN
    active_lead := 1;
END_IF
```

The `AND NOT <other>_faulted` term is what stops the supervisor ever transferring onto a
dead machine. When neither pump is available, `both_failed` is raised rather than the
supervisor silently commanding a pump that cannot run.

The PID is not involved in any of this. It produces one demand; the supervisor decides
delivery. From the loop's point of view a failover is invisible — which is the property
that makes the redundancy safe to add to an already-tuned loop.

**Runtime accumulation** is per pump, counted in whole seconds as a `DINT` by a
self-resetting one-second `TON`, and converted to hours only for display:

```iecst
runtime_hrs := DINT_TO_REAL(runtime_sec) / 3600.0;
```

It is deliberately not accumulated as a `REAL`. Adding a small increment to a large float
stalls once the increment falls below the float's resolution at that magnitude, so a
runtime counter kept as a `REAL` silently stops advancing after it gets large enough.
Integer seconds do not have that failure mode.

## Modbus interface

The PLC is the Modbus TCP **server**, listening on port 502. Ignition's Modbus driver
connects as the client. Holding and Input Registers are each `ARRAY[0..15] OF WORD`;
Coils and Discrete Inputs are each `ARRAY[0..0] OF BYTE`.

| CODESYS variable | Area | Index | Ignition address | Scaling | Ignition tag |
|---|---|---|---|---|---|
| `mb_setpoint` | Holding Registers | 0 | `HR1` | ×10 | `mb_tank_level_setpoint` |
| `mb_tank_level` | Input Registers | 0 | `IR1` | ×10 | `tank_level` |
| `mb_total_flow` | Input Registers | 1 | `IR2` | ×10 | — |
| `mb_pump1_flow` | Input Registers | 2 | `IR3` | ×10 | `pump1_flow` |
| `mb_pump2_flow` | Input Registers | 3 | `IR4` | ×10 | `pump2_flow` |
| `pump1_fault` | Coils | 0 | `C1` | — | `pump1_fault` |
| `pump2_fault` | Coils | 1 | `C2` | — | `pump2_fault` |
| `pump1_running` | Discrete Inputs | 0 | `DI1` | — | `pump1_running` |
| `pump2_running` | Discrete Inputs | 1 | `DI2` | — | `pump2_running` |

Holding Registers and Coils are written by the SCADA client; Input Registers and Discrete
Inputs are read-only from its side. The two Coils are fault injection — the HMI writes
them to fault a pump on demand.

**Addressing offset.** CODESYS numbers its I/O mapping channels from zero; Ignition's
Modbus driver addresses from one by default. `Input Registers[0]` in the CODESYS device
mapping is therefore `IR1` in Ignition. Getting this wrong shifts every value by one
register, which reads as plausible-but-wrong data rather than an obvious failure — it is
worth checking one known value end to end before trusting the rest.

## Design decisions

**Scaled ×10 integers rather than floats.** Modbus has no native float type. A `REAL`
spans two consecutive registers, and the word order is vendor-dependent — the same pair
of registers decodes to a different number depending on whose convention each end
assumes. Multiplying by ten and moving a `WORD` sidesteps the problem entirely, at the
cost of one decimal place, which is more resolution than a tank level needs.

**Unscaling at the Ignition tag layer**, using the driver's linear scale mode rather than
an expression on each binding. It lives in one place, and it works in both directions —
the setpoint written from the HMI is re-scaled on the way down without any extra logic.

**Protocol verified before Ignition was introduced.** The register map was proved with a
standalone Python `pymodbus` client first. When the SCADA layer was added, any problem
was necessarily in the SCADA layer — debugging never involved two unknown layers at once.

**Total flow is summed from both pumps** — `total_flow := pump1.flow + pump2.flow` —
rather than mapped from whichever one is running. That is correct in every configuration,
including the ones that don't exist yet: staging both pumps, or a brief overlap during
transfer. Mapping a single pump's output would need revisiting the moment either is added.

**Both pump blocks are called every scan**, regardless of enable state. An uncalled
function block in IEC 61131-3 is frozen, not stopped — its timers stop advancing and its
outputs hold their last values, so a standby pump that isn't called reports whatever it
was doing when it was last the lead, and its runtime timer stalls mid-count. Calling both
and gating on the `enable` input keeps the standby's state honest.

**Output limiting via the PID block's `Y_MIN` / `Y_MAX`** (0.0 to 10.0) rather than an
`IF` clamp on the result. External clamping produces the same number but hides
`LIMITS_ACTIVE`, which is the block's own report that it is saturated — and that flag is
the input any future staging or anti-windup logic needs.

## The HMI

A 1280 × 768 fixed coordinate Perspective view, served at `/` as "Tank Overview".

- **Tank** — a scaled water column against a 0–100 ruler, with a dashed setpoint marker
  that tracks SP and a live deviation readout beneath.
- **Setpoint** — a bidirectionally bound entry, with a status line that reads
  FILLING / DRAINING / AT SETPOINT against a ±1 % deadband.
- **Pump 1 and Pump 2** — identical cards. Each shows status, flow in L/min, a duty bar,
  and an impeller that rotates only while that pump is running.
- **Alarm strip** — level high (≥ 90 %) and level low (≤ 10 %).
- **Header** — a comms lamp driven by `isGood(tank_level)`, so a dropped Modbus
  connection is a visible condition rather than a screen of stale numbers.

Per-pump status is evaluated in priority order:

```
if(fault, "FAULTED", if(running, "RUNNING", "STOPPED"))
```

Fault is tested first so a faulted pump reads as FAULTED regardless of what the running
bit says. The two states are not mutually exclusive during a transfer, and the more
serious one should win.

**Fault injection** is a separate `PopupTester` view holding a checkbox per pump, bound
bidirectionally to the fault coils. Ticking one faults that pump in the PLC, which is
what makes failover demonstrable live rather than something you have to take on trust.

## Repository layout

```
plc/
  Water Tank PID.project                CODESYS project
  exports/Water Tank PID.xml            PLCopen XML — all four POUs and the device mapping
  exports/                              ST and native export
ignition/
  com.inductiveautomation.perspective/
    views/Main/                         the operator screen
    views/PopupTester/                  fault-injection popup
    stylesheet/stylesheet.css           impeller spin keyframe, dark-theme polish
    page-config/config.json             "/" -> Main
  project.json
docs/SETUP.md                           install and troubleshooting guide
```

## Getting started

**Prerequisites** — Ignition 8.3.x (Maker Edition is sufficient) and CODESYS
Development System V3 with the Control Win V3 runtime, on the same machine or reachable
over the network.

1. **Run the PLC.** Open the CODESYS project, build, and download to the Control Win V3
   runtime. The ModbusTCP Server Device listens on port 502.
2. **Connect Ignition.** Add a Modbus TCP device pointing at the runtime's address.
3. **Create the tags** against the register map above, with linear scaling configured on
   the ×10 signals.
4. **Import the Perspective project** from `ignition/`.
5. **Open `/`** — the page is configured to serve the `Main` view.

Step-by-step detail is in **[docs/SETUP.md](docs/SETUP.md)**.

## Known limitations

- **No runtime equalisation.** Per-pump runtime is accumulated and exposed by
  `FB_PumpSet`, but nothing uses it — the lead only ever changes on a fault. Switching
  the lead once the runtime delta crosses a threshold would spread wear evenly, and more
  importantly would exercise the standby: equipment that never runs degrades in place,
  and a standby pump that has not turned in six months is not a standby, it is an
  assumption.
- **Redundancy state is not published.** `active_lead`, `both_failed` and the two runtime
  counters are computed in the PLC but not mapped to Modbus, so the HMI cannot show which
  pump is lead or warn when both are down. An operator sees one pump fault and the other
  start, with nothing naming the transfer.
- **No pump staging.** `LIMITS_ACTIVE` is exposed by the PID block but unused. Staging the
  second pump on saturation needs the demand normalised against available capacity first —
  otherwise process gain doubles the moment both pumps run, and a loop tuned for one pump
  oscillates.
- **No manual mode**, and therefore no bumpless transfer.
- **Integral windup during failover is unhandled.** The lead can fault while the
  integrator holds a large value, and nothing resets or preloads it across the transfer.
- **No historian or trending.** For a level loop a live SP/PV/output trend is the obvious
  next addition.
- **The alarm strip is display-only.** Ignition's alarm subsystem — acknowledgement,
  shelving, journalling, notification pipelines — is not configured, and pump faults do
  not appear in the strip at all; they are visible only on the pump cards.
- **PID gains are fixed in the PLC.** Tuning from the HMI would need three more registers.
- **No startup/shutdown sequencing or permissives.** Pumps are commanded directly from the
  loop with no interlocks ahead of them.
