<p align="center"><img src="docs/logo.png" width="96" alt="BuildWire logo"></p>

<h1 align="center">BuildWire</h1>

<p align="center">A Windows app for wiring and simulating electrical control panels and small PLC programs.</p>

<p align="center"><a href="https://github.com/Ripver/buildwire/releases/latest/download/buildwire-setup.exe"><b>Download for Windows</b></a> · <a href="https://github.com/Ripver/buildwire/releases">All releases</a></p>

![A direct-on-line motor starter running in BuildWire](docs/screenshots/dol-running.png)

BuildWire is a practice bench for control wiring. You place breakers, contactors, push buttons, overload relays, motors and PLCs on a canvas, connect them terminal to terminal, and press Run. The circuit then behaves the way it is wired: leave out the hold contact and the motor stops when you let go of the button, wire a short and the breaker trips, forget the interlock and both contactors pull in.

It was made for vocational students and the teachers who train them, so the interface is in Indonesian.

## What it does

**Wiring canvas**
- A library of 355 parts (MCB, MCCB, MPCB, RCCB, contactors, auxiliary blocks, timers, relays, push buttons, selectors, pilot lights, meters, motors, power supplies, resistors, capacitors, inductors, DIN rails, enclosures) and 250 schematic symbols.
- Click a terminal and the wire follows the pointer. Left-click on empty canvas to fix a bend, right-click to drop the wire, click the second terminal to finish. Wires without bends are laid by the router: the shortest way around the parts, avoiding crossings and wires on top of each other.
- Every wire carries a printed number marker at both ends. Wires on one potential share a number; wires from the supply take the phase name (L1, L2, L3, N, PE).
- Automatic layout (Alat, Tata letak otomatis) puts the power circuit top to bottom on the left and the controls on the right, ordered so wires drop straight down.
- Parts dropped near a DIN rail clip onto it. A thermal overload relay pushed under a contactor plugs into it, as on a real starter, with no wires between them.
- Auxiliary contact blocks clip onto the front or side of a contactor (or an MPCB or MCB) and switch with it: their NO contacts make and their NC contacts break when it pulls in. The Schneider LC1D09 with a LADN22 and the CHINT NXC-32 with an F4-22 are drawn as one part once the block is fitted.
- AA cells go into 2x and 4x battery holders slot by slot. The holder gives 1.5 V per cell in series, nothing while a slot is empty, and less with a cell put in backwards. Small 3 V and 6 V lamps, buzzers and motors run from them.
- Parts can be resized from their corner grip or the size slider; terminals and wires follow.
- Ready-made circuits to start from: a lamp through a contactor, a DOL starter, forward and reverse, automatic star-delta, PLC start-stop, PLC star-delta, 24 V DC control, a DC motor H-bridge, and a meter bench.

**Simulation**
- The circuit is solved by nodal analysis: a node per terminal, wires as copper (from their drawn length, or a length in metres for a long run), closed contacts as contact resistance, supplies with an internal impedance. Voltage drop, the sharing of current between parallel paths and the fault current of a short circuit come out of it. DC, the mains and a drive's own output frequency are solved separately and added.
- Three-phase motors are induction machines with an equivalent circuit per winding. They start with about five times their rated current, run up to near synchronous speed against a pump-like load, follow star or delta from their wiring, cannot start with a phase missing, and brake and reverse when two phases are swapped.
- Resistors (with colour bands that follow their value), potentiometers with a working knob, electrolytic capacitors and inductors. Capacitors and inductors are stepped in time, so an RC circuit charges along its exponential.
- Protection after the standards: MCBs to IEC 60898-1 with curve B, C or D; MCCBs to IEC 60947-2 with an adjustable Ir; motor breakers and overload relays class 10 to IEC 60947-4-1; RCDs that trip on earth leakage. Magnetic releases act on the computed current, so a B16 trips on a large motor's start, and the breaker nearest a short opens. The inspector draws each device's trip curve with its tolerance band.
- Installation study (Alat, Analisis instalasi): voltage drop per load, P, Q and power factor per source, cables against their current-carrying capacity, Ib ≤ In ≤ Iz, the prospective short-circuit current at each breaker against its breaking capacity, whether a fault at the end of each circuit trips its breaker magnetically, and selectivity between breakers in series. The report lists its assumptions and copies as text.
- Analog timers turn by dragging or scrolling their knob. Overload relays have working TEST, STOP and RESET buttons and current dials.
- Analog and digital meters, pilot lights and buzzers follow the circuit as it changes.

**PLCs**
- Siemens LOGO! 230RCE and 24RCE, and six Schneider Zelio Logic models (SR2B121FU, SR2B121BD, SR2B201FU, SR3B261FU, SR3B261B, SR3B261BD).
- The keypad on each PLC works. Step through the input, output, memory, timer and clock screens, stop and start the program, change timer presets (Set Param), and set the day and time (Set Clock). The clock starts from your computer's time.

**BuildLadder, a ladder editor**
- A Zelio-style grid with five contacts and a coil per row, up to 240 rows.
- Normal, toggle, set and reset coils. Timers in modes A, a, C, B, W, D, PD, T, AC, L and I. Up/down counters. Clock blocks H1 to H8 with weekly on/off schedules.
- Simulates on its own with clickable inputs, or runs inside a PLC on the canvas.
- Opens and saves Zelio Soft 2 `.zm2` files, so a program written here loads in Zelio Soft and the other way round.

**BuildRelay, a relay control schematic editor**
- Draw classic relay control on a blank sheet with IEC symbols, the control and the power circuit together. There are no ready-made circuits; every diagram starts empty.
- Supplies (single phases, three-phase with or without N, DC, a 24 V DC power supply, a control transformer), push buttons, emergency stops, selectors including 1-0-2, limit switches, contactor and relay coils, impulse relays, on-delay, off-delay and flasher timers, NO, NC and changeover contacts, fuses, MCBs, MPCBs, RCDs, isolators, overload relays, lamps, buzzers, bells, sirens, heaters, solenoid valves, and single-phase, three-phase, star-delta, Dahlander and DC motors.
- Wires go point to point: click a terminal, click to bend, click the target terminal, or click the middle of a wire to branch from it.
- Contacts follow the coil, timer or overload relay with the same tag (KM1, KT1, F1).
- Press Simulasi and operate the sheet: buttons act while held, selectors and emergency stops stay where they are put, breakers switch off and trip. Live wires take the colour of their phase, coils and lamps light, motors turn and show forward or reverse, star or delta. A short trips the breaker feeding it, and an earth fault trips the RCD.
- Terminal numbers are printed on every symbol, with auxiliary contacts numbered in turn per contactor (13-14, 21-22, 33-34) and timer contacts 55-58 or 65-68.
- Pilot lamps can be red, green, yellow, blue or white. Wires that cross without joining hop over each other, so only junction dots connect.
- Box select, copy and paste with new tags, dragging junctions and wire runs.
- Diagrams save as `.bwrelay` files and export as PNG or A4 PDF.

**AI assistant (optional)**
- Works with your own API key on any Anthropic-compatible or OpenAI-compatible endpoint (Claude, GPT, DeepSeek and others). The key stays on your computer, encrypted with Windows DPAPI.
- It places parts, draws the wires and writes ladder programs, then runs the simulator to check the result before it reports back.
- Attach a photo or drawing of a panel, a wiring diagram or a ladder program and ask it to copy it. Reading pictures needs a model that accepts images.

## Screenshots

| | |
|---|---|
| ![Home screen](docs/screenshots/home.png) | ![PLC start-stop circuit in the dark theme, the LOGO! screen showing RUN and the clock](docs/screenshots/plc-dark.png) |
| Home screen with the ready-made circuits | A LOGO! running a start-stop program, dark theme |
| ![BuildLadder simulating a timer program](docs/screenshots/buildladder.png) | ![Picking a Zelio module from photos](docs/screenshots/module-picker.png) |
| BuildLadder simulating an on-delay timer opened from a `.zm2` file | Choosing a PLC module for a new ladder program |

## Install

1. Download [`buildwire-setup.exe`](https://github.com/Ripver/buildwire/releases/latest/download/buildwire-setup.exe) (Windows 10 or 11, 64-bit).
2. Run it. It installs for your Windows account only and does not ask for administrator rights.
3. The installer is not code-signed yet, so SmartScreen may say "Windows protected your PC". Click **More info**, then **Run anyway**.

From version 1.4.0, **Bantuan → Cek update** (or **Cek update** on the start page) looks for a newer release, downloads its installer and runs it. Installing a newer version over an older one keeps your settings. When you uninstall, you are asked whether to delete the settings and the stored API key too.

## Limits

Use it for training and early design, not as a substitute for a qualified engineer's calculation.

- The mains are a source of about 5 kA fault current (0.02 + j0.04 Ω). Replace that with your supplier's or transformer's data before trusting short-circuit figures. Short circuits are bolted faults without the voltage factor of IEC 60909.
- Trip curves follow the standards' bands, not any maker's published curve; breaking capacities are the usual value for each class (6 kA for MCBs, 36 kA for MCCBs). Check the datasheet of the actual product.
- Cable capacity uses IEC 60364-5-52 Table B.52.4 (method C, PVC, 30 °C) without grouping or temperature correction.
- Motor parameters are typical of small industrial motors, not of a given motor. Waveforms are not simulated: AC is solved as phasors, and only capacitors, inductors and motor speed change with time.
- The validation tests (`test/validation_test.dart`) check the solver and the study against hand calculations, worked in each test's comments.
- Clock blocks and row comments are not read from or written to `.zm2` files yet. The rest of a Zelio ladder program is.
- The interface is Indonesian only, and only the Windows build is maintained.

## Building from source

You need Flutter 3.47 (stable channel) and Visual Studio 2022 with the "Desktop development with C++" workload.

```text
flutter pub get
flutter test
flutter build windows --release
```

The app ends up in `build\windows\x64\runner\Release`. To build the installer, install [Inno Setup 6](https://jrsoftware.org/isinfo.php) and run

```text
ISCC installer\buildwire.iss
```

which writes `dist\buildwire-setup.exe`.

### Where things are

| Path | Contents |
|---|---|
| `lib/sim/solver.dart` | The circuit solver: topology, the network it builds, states, breakers, motors |
| `lib/sim/mna.dart` | Complex phasors and the sparse nodal-analysis solver, capacitors and inductors |
| `lib/sim/protection.dart` | Trip curves after IEC 60898-1, 60947-2 and 60947-4-1; RCDs |
| `lib/sim/analysis.dart` | The installation study: voltage drop, cables, short circuits, disconnection, selectivity |
| `lib/sim/ladder.dart` | Ladder program model and scan: coils, timers, counters, clock blocks |
| `lib/sim/zm2.dart` | Reading and writing Zelio Soft 2 `.zm2` files |
| `lib/ui/` | Canvas, panels, BuildLadder, home screen, theme |
| `lib/relay/` | BuildRelay: symbols, simulation and editor |
| `lib/ai/` | The assistant: endpoint detection, agent loop, canvas and ladder tools, attachments |
| `assets/devices/` | Part pictures and `index.json`, the part catalogue |
| `assets/symbols/` | Schematic symbols converted to SVG |
| `tools/` | Scripts that build the catalogue, sounds and meter faces |
| `installer/` | Inno Setup script |

## License

The code and BuildWire's own artwork are released under the [MIT License](LICENSE).

Some parts come from others and keep their own licenses:

- Schematic symbols are converted from [QElectroTech elements](https://github.com/qelectrotech/qelectrotech-elements), licensed [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/).
- The fonts [Inter](https://rsms.me/inter/) and [Barlow Condensed](https://github.com/jpt/barlow) are licensed under the SIL Open Font License 1.1 (see `assets/fonts`).
- Flutter and the Dart packages listed in `pubspec.yaml` are under their own licenses.

Product names and logos shown on parts (Schneider Electric, Zelio, Siemens, LOGO!, CHINT and others) belong to their owners. BuildWire is not affiliated with or endorsed by any of them.
