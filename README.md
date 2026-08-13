# Water Tank PID — CODESYS + Ignition SCADA

Closed-loop level control on a soft PLC, with an operator interface built in Ignition
Perspective. A PID loop in CODESYS regulates pump speed to hold a water tank at an
operator-entered setpoint; the loop publishes over OPC UA and Ignition renders and
commands it.

![Ignition Perspective](https://img.shields.io/badge/Ignition-8.3.8%20Perspective-blue)
![CODESYS](https://img.shields.io/badge/CODESYS-Control%20Win%20V3-orange)
![OPC UA](https://img.shields.io/badge/protocol-OPC%20UA-lightgrey)
![IEC 61131-3](https://img.shields.io/badge/IEC%2061131--3-Structured%20Text-green)

![The TankHMI operator screen](docs/images/hmi-overview.png)

---

## Overview

A small but complete control system, built end to end rather than as a single layer:

- **Control** — a PID loop on a 100 ms cyclic task, running on the CODESYS Win V3 soft
  runtime.
- **Transport** — the loop's five process variables published through the runtime's
  built-in OPC UA server and subscribed by an Ignition gateway.
- **Interface** — a single-screen Perspective HMI: tank level, pump status and
  discharge flow, a writable setpoint, and an alarm strip.

The point of the project is the seam between the layers. Anyone can draw a tank; the
work is deciding what belongs in the PLC, what belongs in the HMI, and what the contract
between them looks like.

## Architecture

```mermaid
flowchart LR
    subgraph PLC["CODESYS Control Win V3"]
        LOOP["PID loop<br/>100 ms cyclic task"]
        GVL["GVL_Tank<br/>6 global variables"]
        LOOP --> GVL
    end

    subgraph GW["Ignition Gateway 8.3.8"]
        OPC["OPC UA client"]
        TAGS["[default]<br/>tag provider"]
        OPC <--> TAGS
    end

    HMI["Perspective<br/>TankHMI view"]

    GVL <-->|"opc.tcp://:4840"| OPC
    TAGS <-->|"read + write"| HMI
```

The arrows are bidirectional for a reason. `setpoint` travels back down the same path
the measurements came up, which is what makes this a control interface rather than a
dashboard.

## Control strategy

The controller acts on **error = SP − PV**, where SP is the operator's target level and
PV is the measured level. Both are scaled to 0–100 % in the PLC, so the HMI never needs
to know the tank's geometry — swap the vessel and only the PLC scaling changes.

Output is pump command, 0–100 %, mapped to a 10 L/min rated pump. The loop does not
control level directly; it controls the pump, and level follows.

## Tag contract

Five tags at the root of the `[default]` provider are the entire interface between the
PLC and the HMI. Nothing in the view reaches past them, which means the screen is
portable to any controller that can publish these five.

| Tag | Type | Dir | Units | Drives |
|---|---|---|---|---|
| `tank_level` | Float8 | R | % | Water column, level readout, deviation, both level alarms |
| `setpoint` | Float8 | R/W | % | Entry field, slider, and the dashed SP marker across the tank |
| `pump_flow` | Float8 | R | L/min | Discharge readout, the 0–100 bar, duty figure |
| `pump_running` | Boolean | R | — | Impeller rotation, pipe colour, RUNNING pill |
| `pump_fault` | Boolean | R | — | The PUMP FAULT tile |

The two level alarm trips (≥ 90 %, ≤ 10 %) are expression bindings inside the view, so
they cost no PLC tags. The comms tile reads the *quality* of `tank_level` through
`isGood()` and goes red the instant the OPC UA subscription drops — a dead link is a
visible condition, not a screen full of stale numbers.

## The HMI

A 1280 × 768 fixed coordinate view, hand-authored as `view.json` rather than assembled
by dragging in the Designer. Four regions:

- **Tank** — a scaled water column against a 0–100 ruler, with a dashed setpoint marker
  that tracks SP and a live deviation readout beneath.
- **Setpoint** — numeric entry and slider, both bidirectionally bound, with a status
  line that reads FILLING / DRAINING / AT SETPOINT against a ±1 % deadband.
- **Loop summary** — SP, PV and error as figures, plus a centre-zero deviation bar that
  shows which side of setpoint the process sits on and by how much.
- **Pump** — an impeller that rotates only while `pump_running`, pipes that go live with
  it, discharge flow in L/min, and duty as a percentage of rated.

Below them, an **alarm strip**: level high, level low, pump fault, PLC comms.

Design decisions worth naming: state is encoded in **form as well as number** — a tile
changes ground colour, border and dot, so an abnormal condition reads from across a
room. Severity is separated, with amber for process excursions the operator can act on
and red for equipment and communication faults. And the palette is dark because the
screen is emissive; a control room display shouldn't be a white rectangle at 3 a.m.

## Repository layout

```
plc/
  Water Tank PID.project               CODESYS project
  exports/                             GVL and POU exports, readable without CODESYS
ignition/
  TankHMI.zip                          the view, packaged for Designer import
  views/TankHMI/view.json              the same view as a loose project resource
  stylesheet.css                       impeller spin keyframe, dark-theme polish
  tags/tank-tags-opc.json              the five OPC tags
docs/SETUP.md                          full install, tuning and troubleshooting guide
```

## Getting started

**Prerequisites** — Ignition 8.3.x (Maker Edition is sufficient), CODESYS Development
System V3 with the Control Win V3 runtime, both on the same machine or reachable over
the network.

1. **Publish the PLC variables.** Add a Symbol Configuration to the CODESYS application
   with *Support OPC UA features* enabled, and grant Read/Write on `rSetpoint`.
   Download and run.
2. **Connect the gateway.** Config → OPC UA → Connections → Create new, endpoint
   `opc.tcp://localhost:4840`. Trust the Ignition certificate on the CODESYS side.
3. **Import the tags** from `ignition/tags/tank-tags-opc.json`, then correct each OPC
   item path against your own node IDs.
4. **Import the view** — `ignition/TankHMI.zip` through the Designer, or drop
   `ignition/views/TankHMI/` into the gateway's project directory.
5. **Paste the stylesheet** into Project Browser → Perspective → Stylesheet.
6. **Add a page** in Page Configuration pointing at `TankHMI`.

Step-by-step detail, including the CODESYS GVL declaration and a troubleshooting
section, is in **[docs/SETUP.md](docs/SETUP.md)**.

## Known limitations

- The alarm strip is display-only. Ignition's alarm subsystem — acknowledgement,
  shelving, journalling, notification pipelines — is not wired up.
- No historian, so there's no trend. For a level loop a live SP/PV/output trend is the
  obvious next addition.
- PID gains are fixed in the PLC; tuning from the HMI would need three more tags.
- The loop runs in automatic only. There is no manual mode, and therefore no
  bumpless-transfer handling — adding both is the next thing I'd build.
- Single view, no navigation shell, no user roles or write-permission gating.
