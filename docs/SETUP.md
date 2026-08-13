# Setup guide

Full installation, tuning and troubleshooting reference. For what the project *is*, see
the [README](../README.md).

Built and tested against **Ignition Maker 8.3.8**, Perspective, tag provider `[default]`
with the tags at the **tag root** (no folder).

---

## 1. CODESYS

### Declare the globals

Add a GVL named `GVL_Tank`:

```iecst
VAR_GLOBAL
    rTankLevel   : REAL := 0.0;    // PV,  0..100 %
    rSetpoint    : REAL := 50.0;   // SP,  0..100 %   <- written from Ignition
    rPumpFlow    : REAL := 0.0;    // L/min
    xPumpRunning : BOOL := FALSE;
    xPumpFault   : BOOL := FALSE;
END_VAR
```

`rSetpoint` must be plain `VAR_GLOBAL`, not `VAR_GLOBAL CONSTANT`, or the writes from
Ignition come back rejected.

### Publish them

Add a **Symbol Configuration** object to the application (Add Object → Symbol
Configuration, tick *Support OPC UA features*). Build once so the variable tree
populates, then tick `GVL_Tank` and set access rights on `rSetpoint` to **Read/Write** —
everything else can stay Read. Rebuild and download.

### Check the server

The Control Win V3 runtime hosts its OPC UA server on `opc.tcp://<your-ip>:4840`. Running
the runtime and Ignition on the same machine, `opc.tcp://localhost:4840` works.

### Run the loop

The HMI doesn't care how the PID is implemented — it only reads the six variables above.
`PID_FIXCYCLE` from the `Util` library on a 100 ms task is the conventional choice: feed
it `rTankLevel` and `rSetpoint`, clamp `Y_MIN`/`Y_MAX` to 0–100, and scale `Y` to
`rPumpFlow`.

Worth implementing properly: **anti-windup**. The function block's `LIMITS_ACTIVE`
output tells you when the controller is saturated — stop integrating while it is, or the
integrator keeps accumulating against an output that can't move and the loop overshoots
badly when the level finally arrives.

---

## 2. Ignition gateway

### Connect to the PLC

Gateway web page → **Config → OPC UA → Connections → Create new**, endpoint
`opc.tcp://localhost:4840`. CODESYS's server usually wants a username and password (the
Windows account set in the runtime's *Device → Change Communication Policy*) and will
reject the connection until you **trust Ignition's certificate** — that's on the CODESYS
side, under the runtime's security screen.

Name the connection **`CODESYS OPC UA`** so it matches the tag export.

### Create the tags

**Designer → Tag Browser →** select the `[default]` provider **→ import icon →**
`ignition/tags/tank-tags-opc.json`.

If `tank_level`, `pump_flow` and `setpoint` already exist, set the **Collision Policy**
to **Ignore** so the import only adds the two new tags and leaves your working ones
alone.

Then correct the OPC item paths. The exported ones are placeholders in the shape CODESYS
uses:

```
ns=4;s=|var|CODESYS Control Win V3 x64.Application.GVL_Tank.rTankLevel
```

The namespace index, device name and application name will all differ on your machine.

**Setting them without drag-and-drop** (the Designer's DnD throws
`InvalidDnDOperationException` on some Windows configurations):

1. Double-click the tag to open the **Tag Editor**.
2. With Value Source set to `OPC`, find the **OPC Item Path** row.
3. Click the **browse button** at the right of that field.
4. Drill down: `Objects → DeviceSet → CODESYS Control Win V3 x64 → Resources →
   Application → GlobalVars → GVL_Tank → rTankLevel`.
5. OK. Confirm **OPC Server** on the same tag names your connection.

The gateway's **OPC Quick Client** browses the same tree in a browser if you'd rather
read the node IDs off and paste them. It's also a useful cross-check: if Quick Client
can't read a variable, the problem is the CODESYS symbol configuration, not Ignition.

Verify each tag shows a live value at **Good** quality before moving on.

### Import the view

**Option A — Designer import.** Project Browser → Perspective → Views → right-click the
**Views** folder → **Import…** → `ignition/TankHMI.zip`.

**Option B — drop the files in.** More reliable if A complains.

1. **Close the Designer.** With the project loaded it can write its cached copy back
   over yours.
2. Go to `…\Ignition\data\projects\<YourProject>\`.
3. Find where your existing views live — a `views` directory under the Perspective
   resource folder.
4. Copy `ignition/views/TankHMI/` in beside them.
5. Reopen the Designer. If it doesn't appear, **Project → Update Project**.

The view lands at path `TankHMI`. To nest it, create folders in the Designer and drag it
— don't rename the JSON.

### Paste the stylesheet

**Project Browser → Perspective → Stylesheet**, paste in `ignition/stylesheet.css`. If
the project already has a stylesheet, append rather than replace; the `@keyframes
pump-spin` block and the `.pump-spin` / `.psc-pump-spin` rule are the required parts.

This is what makes the impeller rotate. Skip it and the pump icon just changes colour.

### Add a page

The view is a 1280 × 768 fixed coordinate container, so it wants a page of its own
rather than being embedded. **Perspective → Page Configuration → +**, URL `/tank`,
primary view `TankHMI`. It's then at
`http://<gateway>:8088/data/perspective/client/<YourProject>/tank`.

### Save

**Ctrl+S.** Nothing reaches the gateway until you do.

---

## 3. Verification pass

- All five tags show **Good** quality in the Tag Browser.
- Typing a value into the setpoint field and pressing Enter: the number comes back from
  the PLC rather than snapping to its old value. That's the bidirectional binding
  working.
- Dragging the slider to 95 turns the LEVEL HIGH tile amber.
- With `pump_running` true, the impeller rotates.
- The deviation bar on the loop summary card grows to the right of centre while the tank
  is below setpoint, and to the left while it is above.

---

## Tweaking the screen

Every item below is a plain expression binding, editable in the Designer's binding
editor. Paths are `Component → property`.

| To change | Where |
|---|---|
| Rated pump flow (bar + DUTY scale, currently 100 L/min) | `PumpCard/FlowBar/BarFill → position.basis` and `PumpCard/StatValueDuty → props.text`. Replace the **divisor** in `/ 100 * 100` with your rated flow; leave the `* 100` and the `min(100, …)` alone — those are about percent, not flow. Then edit the `BarMax` label text |
| High-level alarm trip (90 %) | `AlarmLevelHigh` — four bindings plus the `Detail` label text |
| Low-level alarm trip (10 %) | `AlarmLevelLow` — same four |
| "AT SETPOINT" deadband (±1.0 %) | `SetpointCard/LoopStatus → props.text` and `props.style.color`; `LoopCard/StatValueErr → props.style.color`; `LoopCard/DeviationFill → props.style.backgroundColor` |
| Deviation bar span (currently ±50 %) | `LoopCard/DeviationFill → position.width` and `position.x`. Both divide by `50` — change each, and edit the `ScaleMinus` / `ScalePlus` label text |
| Tank graphic geometry | `TankCard/TankShell` is 190 × **340** px at y=**112**. The setpoint marker maths (`451 − sp/100*340`, `443 − sp/100*340`) derives from those two numbers — change the shell and change the marker to match |
| Level units (litres instead of %) | The tank fill uses `position.basis` as a percentage, so keep the *fill* on 0–100 and change only the `LevelValue` label to a scaled expression |

Colours live inline in each component's `style`:

| Role | Hex |
|---|---|
| Background | `#0B1119` |
| Card | `#131C29` |
| Border | `#22314A` |
| Text — primary / secondary / muted | `#E6EFFA` / `#7A93AE` / `#526C89` |
| Accent | `#34D3EE` |
| Water gradient | `#4FC3F7 → #1E7FD4 → #0F4C8A` |
| Good / warning / fault | `#34D399` / `#FBBF24` / `#F87171` |

---

## Troubleshooting

**A component shows "Component not found"** — the type name isn't in your install.
Delete it and drop the equivalent in from the palette. Everything used is stock
Perspective: `ia.display.label`, `ia.display.icon`, `ia.container.coord`,
`ia.container.flex`, `ia.input.numeric-entry-field`, `ia.input.slider`,
`ia.input.toggle-switch`.

**Water doesn't move** — `Water → position.basis` must be bound to an expression
returning a *string* like `"62.5%"`. If it shows `62.5` with no `%`, the concatenation
got dropped.

**Impeller won't spin** — the stylesheet has to be pasted into the project; a view can't
carry a `@keyframes` rule. If it is pasted and the icon is still static, inspect it in
the browser: Perspective writes style classes with a `psc-` prefix, so the element
should read `class="… psc-pump-spin"`. The shipped stylesheet matches both the prefixed
and unprefixed selectors.

**Setpoint won't write** — check `bidirectional: true` survived on both `SetpointEntry`
and `SetpointSlider`, and that CODESYS granted Read/Write on the symbol. A one-way
binding fails silently, which is the annoying part.

**`InvalidDnDOperationException: No drop current`** — a Java Swing drag-and-drop failure,
not a project problem. Restart the Designer first; once a drag fails this way every
subsequent drag throws the same exception. If it persists, the usual culprits are
clipboard managers and screen-capture tools with system-wide hooks, mixed-DPI
multi-monitor setups, running the Designer elevated, or an RDP session. Use the OPC Item
Path browse button instead of dragging.

**Everything reads 0 behind a grey overlay** — bad tag quality. That's the PLC COMMS
tile doing its job; fix the OPC connection first.
