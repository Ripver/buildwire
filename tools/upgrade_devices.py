"""Post-process assets/devices/index.json. Run after sync_assets.py and import_extracted.py.

usage: python -I upgrade_devices.py

- Removes the old generic_* starter devices, keeping only the AC/DC sources.
- Gives chosen raster devices the simulation the old generics had: 3-phase motor, on-delay timer, overload relay.
- Adds a `group` to every device (MCB, MCCB, Kontaktor, ...), used to group the library panel.

Safe to run repeatedly. It never overwrites an existing image, so replaced artwork is kept.
"""
import copy
import json
import re
import shutil
import sys
from pathlib import Path

TOOLS = Path(__file__).resolve().parent
sys.path.insert(0, str(TOOLS))
from import_extracted import EXTRACTED, slugify  # noqa: E402
from make_zelio import zelio_devices  # noqa: E402

DEVICES = TOOLS.parent / "assets" / "devices"
INDEX = DEVICES / "index.json"

KEEP_GENERIC = {"generic_source_ac", "generic_source_ac3", "generic_source_adjustable", "generic_source_dc24",
                "generic_source_dc_adjustable", "generic_motor_dc", "generic_junction"}

# Generic devices that belong in a group other than the sources.
GENERIC_GROUP = {"generic_motor_dc": "Motor", "generic_junction": "Titik sambung"}

FOLDER_GROUP = {
    "MCB": "MCB", "MCCB": "MCCB", "MPCB": "MPCB", "RCCB": "RCCB",
    "THERMAL OVERLOAD RELAYS": "Overload relay (TOR)",
    "PHASE PROTECTION RELAY": "Relay proteksi fasa", "PHASE MONITORING RELAYS": "Relay proteksi fasa",
    "CONTACTORS": "Kontaktor", "SIGNALING": "Lampu indikator dan buzzer",
    "ENCAPSULATED RELAY": "Relay", "TIMERS": "Timer", "SAFETY RELAY": "Relay safety",
    "PLC": "PLC", "DRIVES": "Inverter (VFD)", "SENSORS": "Sensor", "METERS & INSTRUMENTS": "Alat ukur",
    "PASSIVE COMPONENTS": "Komponen pasif", "SOCKET OUTLETS": "Stopkontak",
    "DIN RAIL": "Rel DIN", "ENCLOSURES": "Box panel",
}


def group_of(top: str, rel: str) -> str:
    text = rel.lower()
    if top == "CONTROL DEVICES":
        if "emergencia" in text:
            return "Tombol darurat"
        if re.search(r"selector|opas|np2-bd|np8|c3ss1", text):
            return "Selektor"
        if re.search(r"interr?uptor|change over", text):
            return "Saklar"
        return "Tombol tekan"
    if top == "POWER SUPPLY":
        if "borne" in text:
            return "Terminal"
        return "Trafo" if "transformador" in text else "Power supply DC"
    if top == "DISTRIBUTION":
        return "Terminal" if rel.startswith("TERMINAL") else "Busbar dan distribusi"
    if top == "ACTUATORS":
        return "Motor" if "motor" in text else "Beban"
    if top == "AUXILIARY BLOCKS":
        return "Timer" if "temporizador" in text else "Kontak bantu"
    return FOLDER_GROUP.get(top, top.title())


def extracted_groups() -> dict[str, str]:
    groups = {}
    for top in sorted(p for p in EXTRACTED.iterdir() if p.is_dir()):
        for comp in top.rglob("component.json"):
            raw = json.loads(comp.read_text(encoding="utf-8")).get("id") or comp.parent.name
            groups[slugify(raw)] = group_of(top.name, comp.parent.relative_to(top).as_posix())
    return groups


# --- Simulation upgrades -------------------------------------------------------------------------

def motor3(dev):
    dev["behavior"] = {
        "kind": "motor3", "pe": "PE",
        # Drawn over the shaft end of the front bell; drives inertia and the speed-following motor sound.
        "rotor": {"cx": 0.765, "cy": 0.68, "r": 0.09, "style": "motor"},
        "controls": [{"key": "power_w", "label": "Daya", "unit": "W", "min": 5, "max": 15000, "default": 2200}],
    }
    dev["ratings"] = {"rated_voltage_v": 400, "power_w": 2200}
    dev["loop_sounds"] = {"run_fwd": "motor_run_3p", "run_rev": "motor_run_3p"}
    return {"stopped": "off", "run_fwd": "on", "run_rev": "on"}, "stopped"


def overload(dev):
    rated = dev["ratings"].get("rated_current_a", 10)
    dev["behavior"] = {
        "kind": "switchgear",
        "contacts": [
            {"a": "1", "b": "2", "closed": ["normal", "tripped"]},
            {"a": "3", "b": "4", "closed": ["normal", "tripped"]},
            {"a": "5", "b": "6", "closed": ["normal", "tripped"]},
            {"a": "95", "b": "96", "closed": ["normal"]},
            {"a": "97", "b": "98", "closed": ["tripped"]},
        ],
        "operate": {"type": "click", "map": {"normal": "tripped", "tripped": "normal"}},
        "operate_hint": "Klik untuk uji trip, klik lagi untuk reset.",
        "controls": [{"key": "rated_current_a", "label": "Arus setting", "unit": "A", "min": 1, "max": 100, "default": rated}],
        "thermal": {"trip_state": "tripped", "instant_multiple": 0},
    }
    dev["sounds"] = {"normal_to_tripped": "overload_trip", "tripped_to_normal": "button_release"}
    return {"normal": "on", "tripped": "tripped"}, "normal"


def timer_on(dev):
    coil = dev["behavior"].get("coil") or {"a": "A1", "b": "A2", "volts": 230, "supply": "ac"}
    dev["behavior"] = {
        "kind": "timer_on", "coil": coil,
        "contacts": [{"a": "15", "b": "18", "closed": ["closed"]}, {"a": "15", "b": "16", "closed": ["open", "timing"]}],
        "default_time_s": 3, "controls": [],
    }
    dev["ratings"] = {**dev["ratings"], "coil_voltage_v": coil.get("volts", 230), "time_s": "0,1-999"}
    dev["sounds"] = {"open_to_closed": "relay_on", "closed_to_open": "relay_off", "timing_to_closed": "relay_on"}
    dev["loop_sounds"] = {"timing": "timer_tick"}
    return {"open": "open", "timing": "open", "closed": "closed"}, "open"


def psu(volts):
    """A 230 V AC to DC supply. Each DC level is its own net, labelled with its voltage by the solver."""
    def apply(dev):
        dev["behavior"]["outputs"] = {"DC+1": "DC+", "DC+2": "DC+", "DC-1": "DC-", "DC-2": "DC-"}
        dev["behavior"]["dc_volts"] = volts
        dev["ratings"] = {**dev["ratings"], "voltage_v": volts}
        return None, None
    return apply


def sensor_pnp(dev):
    """3-wire PNP proximity sensor: BN +, BU -, BK output. A target (toggled by clicking) switches BK to BN while the
    sensor is powered. The imported data closed BN-BK and BU-BK together, a dead short across the supply."""
    dev["behavior"] = {
        "kind": "sensor_pnp", "controls": [],
        "contacts": [{"a": "BN", "b": "BK", "closed": ["on"]}],
        "operate": {"type": "click", "map": {"idle": "target", "target": "idle", "on": "idle"}},
        "operate_hint": "Klik untuk mendekatkan atau menjauhkan benda logam. LED menyala saat terdeteksi (perlu 10-30 V DC di BN-BU).",
        "glow": {"cx": 0.27, "cy": 0.62, "r": 0.022, "color": "#ffb020"},
    }
    dev["ratings"] = {**dev["ratings"], "voltage_v": "10-30 DC", "output": "PNP NO"}
    return {"idle": "on", "target": "on", "on": "on"}, "idle"


def sensor_2wire(dev):
    """2-wire proximity sensor: switches its own circuit, AC or DC, like a contact in series with the load."""
    dev["behavior"] = {
        "kind": "switchgear", "controls": [],
        "contacts": [{"a": "BN", "b": "BU", "closed": ["on"]}],
        "operate": {"type": "click", "map": {"idle": "on", "on": "idle"}},
        "operate_hint": "Klik untuk mendekatkan atau menjauhkan benda logam.",
        "glow": {"cx": 0.27, "cy": 0.58, "r": 0.022, "color": "#ffb020"},
    }
    return {"idle": "on", "on": "on"}, "idle"


def relay_24_acdc(dev):
    # Sold as a 24 V AC/DC relay; the imported data said 230 V AC.
    dev["behavior"]["coil"] = {**dev["behavior"]["coil"], "volts": 24, "supply": "both"}
    return None, None


UPGRADES = {
    "power_supply_100_minus_240vac_12vdc_5a": psu(12),
    "power_supply_100_minus_240vac_24vdc_5a": psu(24),
    "power_supply_100_minus_240vac_48vdc_5a": psu(48),
    "sensor_de_proximidad_inductivo_3_hilos_dc": sensor_pnp,
    "sensor_de_proximidad_inductivo_2_hilos_ac_minus_dc": sensor_2wire,
    "schneider_harmony_relay_rsl1pvbu": relay_24_acdc,
    "motor_6_terminales": motor3,
    "chint_nr2_25": overload,
    "abb_tf42": overload,
    "chint_jss48a": timer_on,
    "abb_ct_c": timer_on,
    "selec_800s": timer_on,
    "multispan_dt60s": timer_on,
    "abb_ct_erc_12": timer_on,
}


PILOT = {"cx": 0.5, "cy": 0.5, "r": 0.4}
GLOW = {
    "piloto_led_amarillo": {**PILOT, "color": "#ffc53d"},
    "piloto_led_verde": {**PILOT, "color": "#52c41a"},
    "piloto_led_rojo": {**PILOT, "color": "#ff4d4f"},
    "piloto_led_azul": {**PILOT, "color": "#4dabf7"},
    "piloto_led_blanco": {**PILOT, "color": "#ffffff"},
    "foco_led": {"cx": 0.5, "cy": 0.27, "r": 0.45, "color": "#ffe08a"},
}

BREAKER_SOUNDS = {"off_to_on": "breaker_on", "on_to_off": "breaker_off", "on_to_tripped": "breaker_trip", "tripped_to_off": "breaker_off"}


def add_sounds(dev):
    """Give a silent imported device the sounds of the starter device of the same kind."""
    if dev.get("sounds") or dev.get("loop_sounds"):
        return
    behavior, states = dev["behavior"], list(dev["states"])
    kind, group = behavior.get("kind"), dev.get("group", "")
    if kind == "switchgear" and behavior.get("protective") and "tripped" in states:
        dev["sounds"] = dict(BREAKER_SOUNDS)
    elif kind == "coil" and group == "Kontaktor":
        dev["sounds"] = {"open_to_closed": "contactor_close", "closed_to_open": "contactor_open"}
        dev["loop_sounds"] = {"closed": "contactor_hum"}
    elif kind == "coil":
        dev["sounds"] = {"open_to_closed": "relay_on", "closed_to_open": "relay_off"}
    elif kind == "switchgear" and behavior.get("operate"):
        press = "estop_press" if group == "Tombol darurat" else "button_press"
        mapping = behavior["operate"].get("map", {})
        dev["sounds"] = {f"{a}_to_{b}": press if a == dev["default_state"] else "button_release" for a, b in mapping.items()}
    elif kind == "load" and "buzzer" in dev["id"]:
        dev["loop_sounds"] = {"on": "buzzer_loop"}
    elif kind == "load" and "pump" in dev["id"]:
        # Its own sound: mostly water, not the motor loop (tools/make_pump_sounds.py).
        dev["loop_sounds"] = {"on": "pump_run"}
    elif kind == "load" and group == "Motor":
        dev["loop_sounds"] = {"on": "motor_run_1p"}


# Where each meter's display sits on its photo (fractions of width/height) and what it shows.
# A line holds fields split by "|": V, A, kA, kW, kWh, Hz, or "V:L1-L2" for the voltage between two terminals.
LCD_BLUE = {"bg": "#C3D8EA", "fg": "#14202C"}
DISPLAYS = {
    "chint_ddsu666": [{"rect": [0.215, 0.305, 0.665, 0.215], "lines": ["kWh", "V|A"], **LCD_BLUE}],
    "chint_ddsu666_ct": [{"rect": [0.305, 0.315, 0.495, 0.225], "lines": ["V", "A", "kW"], **LCD_BLUE}],
    "chint_dssu666": [{"rect": [0.295, 0.175, 0.63, 0.50], "lines": ["V", "A", "kW", "kWh", "Hz"], "bg": "#D2E5F5", "fg": "#1B3F99"}],
    "chint_pd666": [{"rect": [0.245, 0.33, 0.635, 0.155], "lines": ["kWh", "V|A"], **LCD_BLUE}],
    "chint_dtsu666": [{"rect": [0.255, 0.24, 0.625, 0.34], "lines": ["V", "kW", "kWh"], **LCD_BLUE}],
    "chint_zty0_4s": [{"rect": [0.075, 0.15, 0.85, 0.515], "lines": ["V|A", "kW|Hz", "kWh"], "style": "tft", "bg": "#0F1C34", "fg": "#F2F6FA"}],
    "multifunction_power_meter_ct": [{"rect": [0.225, 0.245, 0.575, 0.48], "lines": ["V", "A", "kW", "Hz"], "bg": "#A9CDE6", "fg": "#102030"}],
    "tense_em06": [
        {"rect": [0.175, 0.155, 0.205, 0.29], "lines": ["V:L1-L2", "V:L2-L3", "V:L3-L1"], "style": "seg", "bg": "#1C0606", "fg": "#FF3B2F"},
        {"rect": [0.565, 0.155, 0.215, 0.29], "lines": ["kA", "kA", "kA"], "style": "seg", "bg": "#1C0606", "fg": "#FF3B2F"},
    ],
}

# Analog dials: a needle-free face from tools/make_meter_faces.py, the pivot, and value-to-angle points read off the scale.
GAUGES = {
    "oumik_m72_voltmeter": {
        "value": "V", "face": "oumik_m72_voltmeter__face.webp", "pivot": [0.697, 0.538], "length": 0.48, "min": 0, "max": 500,
        "scale": [[0, 180], [100, 160.9], [200, 143.8], [300, 126.1], [400, 108.2], [500, 90]],
    },
    "oumik_frequency_meter": {
        "value": "Hz", "face": "oumik_frequency_meter__face.webp", "pivot": [0.578, 0.574], "length": 0.47, "min": 45, "max": 65,
        "scale": [[45, 177.4], [50, 148.8], [55, 120.1], [60, 95.4], [65, 76.0]],
    },
}


# Devices with a working keypad: the screen and each key, as [x, y, w, h] fractions of the photo.
PANELS = {
    "logo_230rce": {
        "lcd": [0.05, 0.375, 0.43, 0.315], "bg": "#9DC08B", "fg": "#14240F", "off": "#5F7466",
        "keys": {
            "up": [0.728, 0.384, 0.094, 0.081], "left": [0.628, 0.467, 0.093, 0.081],
            "right": [0.833, 0.467, 0.094, 0.081], "down": [0.728, 0.549, 0.094, 0.079],
            "esc": [0.628, 0.630, 0.092, 0.082], "ok": [0.832, 0.630, 0.094, 0.082],
        },
    },
}


# Digital timers: the 4-digit display (shows XXX.X seconds), the status LEDs and the keys, as [x, y, w, h] fractions.
TIMER_PANELS = {
    "chint_jss48a": {
        "display": [0.222, 0.232, 0.559, 0.213], "fg": "#FF2A1F", "bg": "#160606",
        "leds": {"out": [0.136, 0.264, 0.046, 0.046, "#FF3B30"], "run": [0.136, 0.350, 0.046, 0.046, "#3DDC84"]},
        "keys": {
            "set": [0.157, 0.502, 0.103, 0.098], "up": [0.327, 0.502, 0.101, 0.098], "down": [0.462, 0.502, 0.103, 0.098],
            "left": [0.600, 0.502, 0.103, 0.098], "right": [0.735, 0.502, 0.103, 0.098],
        },
    },
}


# Thermal overload relays with working front controls: TEST trips, STOP opens 95-96 while held, RESET clears a trip,
# and the dial sets the trip current. Areas are [x, y, w, h] fractions of the photo; the dial range follows its print.
# "seat": where the relay's body starts below its pins (fraction of its height); plugged under a contactor, everything
# above that line sits behind the contactor.
TOR_PANELS = {
    "chint_nr2_25": {
        "seat": 0.22,
        "test": [0.46, 0.33, 0.24, 0.05], "stop": [0.47, 0.39, 0.21, 0.13], "reset": [0.70, 0.385, 0.22, 0.135],
        "dial": {"rect": [0.09, 0.36, 0.30, 0.21], "cx": 0.24, "cy": 0.466, "r": 0.13, "min": 17, "max": 25, "start": 180, "sweep": 215},
    },
    "abb_tf42": {
        "seat": 0.24,
        "test": [0.40, 0.345, 0.18, 0.04], "stop": [0.47, 0.395, 0.17, 0.11], "reset": [0.71, 0.40, 0.22, 0.115],
        "dial": {"rect": [0.08, 0.38, 0.29, 0.15], "cx": 0.225, "cy": 0.455, "r": 0.12, "min": 13, "max": 21, "start": 90, "sweep": 130},
    },
}

# Analog timers whose knob turns: its centre and radius (fractions of the photo width), and the time range it covers.
TIMER_KNOBS = {
    "selec_800s": {"cx": 0.50, "cy": 0.502, "r": 0.24, "min": 0.5, "max": 60},
    "multispan_dt60s": {"cx": 0.463, "cy": 0.478, "r": 0.20, "min": 0.5, "max": 60},
    "abb_ct_c": {"cx": 0.48, "cy": 0.423, "r": 0.185, "min": 0.1, "max": 600, "log": True},
    "abb_ct_erc_12": {"cx": 0.50, "cy": 0.622, "r": 0.167, "min": 0.5, "max": 10},
}


def add_controls(dev):
    behavior = dev["behavior"]
    if dev["id"] in TOR_PANELS:
        panel = TOR_PANELS[dev["id"]]
        behavior["tor_panel"] = panel
        dial = panel["dial"]
        for control in behavior.get("controls", []):
            if control["key"] == "rated_current_a":
                control.update({"min": dial["min"], "max": dial["max"], "default": dial["max"]})
        # Held STOP is its own state: the main poles stay closed, only 95-96 opens. It looks like "normal".
        states = dev["states"]
        if "stop" not in states and "normal" in states:
            stop_image = DEVICES / f'{dev["id"]}__stop.webp'
            if not stop_image.exists():
                shutil.copyfile(DEVICES / f'{dev["id"]}__normal.webp', stop_image)
            states["stop"] = "stop"
        if "stop" not in behavior.get("operate", {}).get("map", {}):
            for contact in behavior.get("contacts", []):
                if "normal" in contact["closed"] and "tripped" in contact["closed"] and "stop" not in contact["closed"]:
                    contact["closed"].append("stop")
    if dev["id"] in TIMER_KNOBS:
        behavior["knob"] = TIMER_KNOBS[dev["id"]]


# Terminal numbers that differ from what is printed on the part's picture.
TERMINAL_RENAMES = {
    "chint_f4_11": {"13": "53", "14": "54", "21": "61", "22": "62"},
}


# Contacts that switch the wrong way in the source data, by part: (terminal, terminal) -> states it is closed in.
CONTACT_FIXES = {
    # Intermediate (4-way) switch: straight through at rest, crossed when switched.
    "interuptor_cruzado_4_vias": {("1A", "2A"): ["off"], ("2B", "1B"): ["off"], ("1A", "2B"): ["on"], ("2A", "1B"): ["on"]},
    # Double two-way switch: the first digit of the state is the first switch, the second digit the second.
    "interruptor_de_conmutacion_doble": {
        ("COM1", "L1a"): ["s00", "s01"], ("COM1", "L2a"): ["s10", "s11"],
        ("COM2", "L1b"): ["s00", "s10"], ("COM2", "L2b"): ["s01", "s11"],
    },
    # 1-0-2 selector with 1NO+1NC: turned left it makes the NO, turned right it breaks the NC, in the middle neither.
    "selector_de_3_posiciones_1no_plus_1nc": {("3A", "4A"): ["pos0"], ("1A", "2A"): ["pos0", "pos1"]},
}


def _digits(terminal):
    return "".join(ch for ch in terminal if ch.isdigit())


def fix_busbar(dev):
    """A neutral or earth busbar is one bar of metal: every terminal on it is joined, not just the first two."""
    if not dev["id"].startswith(("barra_de_neutro", "barra_de_tierra")):
        return
    ids = [t["id"] for t in dev["terminals"]]
    states = list(dev["states"])
    dev["behavior"]["contacts"] = [{"a": ids[0], "b": other, "closed": states} for other in ids[1:]]


def fix_contacts(dev):
    """Puts break (NC) contacts the right way round: closed at rest, open when the button or switch is operated."""
    behavior = dev["behavior"]
    contacts = behavior.get("contacts", [])
    if not contacts or "operate" not in behavior:
        return
    rest = dev["default_state"]
    operated = [st for st in dev["states"] if st != rest]
    # Emergency stops and plain two-position selectors: x1-x2 break, x3-x4 make.
    if dev["id"].startswith(("parada_de_emergencia_", "selector_de_2_posiciones_")):
        for contact in contacts:
            a, b = _digits(contact["a"])[-1:], _digits(contact["b"])[-1:]
            if {a, b} == {"1", "2"}:
                contact["closed"] = [rest]
            elif {a, b} == {"3", "4"}:
                contact["closed"] = list(operated)
    # A changeover written as 11-12 and 11-14 that both close when operated: 11-12 is the break side.
    pairs = {(c["a"], c["b"]): c for c in contacts}
    for (a, b), contact in pairs.items():
        da, db = _digits(a), _digits(b)
        if len(da) == 2 and len(db) == 2 and da[0] == db[0] and da[1] == "1" and db[1] == "2":
            make = pairs.get((a, a[:-1] + "4")) or pairs.get((a, a[:-1] + "3"))
            if make is not None and make["closed"] == contact["closed"] and rest not in contact["closed"]:
                contact["closed"] = [st for st in dev["states"] if st not in make["closed"]]
    for contact in contacts:
        fixed = CONTACT_FIXES.get(dev["id"], {}).get((contact["a"], contact["b"]))
        if fixed is not None:
            contact["closed"] = fixed


def aux_block(dev):
    """Auxiliary contact blocks mount on a contactor (or an MPCB or MCB) and follow it.

    A block is "on" at rest and "closed" when its host pulls in or switches on. Its contacts are NO or NC by the
    function digit of their terminal numbers: x3-x4 make, x1-x2 break. It looks the same in both states.
    """
    if dev.get("group") != "Kontak bantu":
        return
    behavior = dev["behavior"]
    renames = TERMINAL_RENAMES.get(dev["id"], {})
    for terminal in dev["terminals"]:
        terminal["id"] = renames.get(terminal["id"], terminal["id"])
    for contact in behavior.get("contacts", []):
        contact["a"] = renames.get(contact["a"], contact["a"])
        contact["b"] = renames.get(contact["b"], contact["b"])
    size = dev["size_mm"]
    if "guardamotor" in dev["id"]:
        host = "MPCB"
    elif dev["id"].startswith("abb_s2c"):
        host = "MCB"
    else:
        host = "Kontaktor"
    behavior["aux_mount"] = {"host": host, "side": size["height"] / size["width"] >= 5}
    behavior["static_image"] = True
    states = dev["states"]
    if "on" not in states:
        states["on"] = next(iter(states.values()))
    if "closed" not in states:
        states["closed"] = states["on"]
    dev["default_state"] = "on"
    for contact in behavior.get("contacts", []):
        digits = "".join(ch for ch in contact["a"] if ch.isdigit())
        if digits == "".join(ch for ch in contact["b"] if ch.isdigit()):
            # A doubled terminal (21 and 21b) is one piece of metal: always joined.
            contact["closed"] = ["on", "closed"]
        else:
            contact["closed"] = ["closed"] if digits[-1:] in ("3", "4") else ["on"]


def add_display(dev):
    if dev["id"] in TIMER_PANELS:
        dev["behavior"]["timer_panel"] = TIMER_PANELS[dev["id"]]
    if dev["id"] in PANELS:
        dev["behavior"]["panel"] = PANELS[dev["id"]]
        meter = dev["behavior"].get("meter")
        if meter is not None and "a" not in meter:
            del dev["behavior"]["meter"]
    meter = dev["behavior"].get("meter")
    if dev["id"] in DISPLAYS:
        meter = dev["behavior"].setdefault("meter", {})
        meter.pop("screen", None)
        meter.pop("show", None)
        meter["screens"] = DISPLAYS[dev["id"]]
    if dev["id"] in GAUGES and meter is not None:
        meter.pop("screen", None)
        meter.pop("show", None)
        meter["gauge"] = GAUGES[dev["id"]]


def upgrade(dev, fn):
    images, default = fn(dev)
    if images is None:
        return
    for state, source in images.items():
        dst = DEVICES / f'{dev["id"]}__{state}.webp'
        if not dst.exists():
            shutil.copyfile(DEVICES / f'{dev["id"]}__{source}.webp', dst)
    dev["states"] = {state: state for state in images}
    dev["default_state"] = default


# 24 V DC versions of common parts: same photos, a DC coil or lamp. (source id, new id, name)
DC_VARIANTS = [
    ("piloto_led_verde", "piloto_led_verde_24vdc", "Green LED Pilot Light 24 V DC"),
    ("piloto_led_rojo", "piloto_led_rojo_24vdc", "Red LED Pilot Light 24 V DC"),
    ("piloto_led_amarillo", "piloto_led_amarillo_24vdc", "Yellow LED Pilot Light 24 V DC"),
    ("piloto_led_azul", "piloto_led_azul_24vdc", "Blue LED Pilot Light 24 V DC"),
    ("piloto_led_blanco", "piloto_led_blanco_24vdc", "White LED Pilot Light 24 V DC"),
    ("schneider_rxm4ab2p7", "schneider_rxm4ab2bd", "Schneider Electric RXM4AB2BD + RXZE2M114 (24 V DC)"),
    ("chint_nxc32", "chint_nxc32_24vdc", "CHINT NXC-32 (koil 24 V DC)"),
    ("siren_buzzer_220v", "siren_buzzer_24vdc", "Siren buzzer 24 V DC"),
    ("logo_230rce", "logo_24rce", "LOGO! 24RCE (24 V DC)"),
]


def dc_variant(source, new_id, name):
    dev = copy.deepcopy(source)
    dev["id"], dev["name"], dev["name_id"] = new_id, name, name
    behavior = dev["behavior"]
    for key in ("coil", "load", "input"):
        if behavior.get(key):
            behavior[key] = {**behavior[key], "volts": 24, "supply": "dc"}
    if behavior.get("kind") == "plc":
        dev["note"] = "Terminal L = L+ (24 V), N = M (0 V). Input aktif bila diberi 24 V DC terhadap M."
    for state in list(dev["states"]) + ["preview"]:
        src, dst = DEVICES / f'{source["id"]}__{state}.webp', DEVICES / f'{new_id}__{state}.webp'
        if src.exists() and not dst.exists():
            shutil.copyfile(src, dst)
    dev["states"] = {state: f"{new_id}__{state}.webp" for state in dev["states"]}
    return dev


def generic_dc_devices(index):
    by_id = {dev["id"]: dev for dev in index}
    base = by_id["generic_source_dc24"]
    supply = copy.deepcopy(base)
    supply.update({
        "id": "generic_source_dc_adjustable", "name": "Adjustable DC Supply", "name_id": "Sumber DC Dapat Diatur",
        "size_mm": {"width": 50.0, "height": 62.0}, "ratings": {"voltage_v": "0-60"},
        "terminals": [{"id": "+", "x": 0.26, "y": 0.8548, "side": "bottom", "class": "power"},
                      {"id": "-", "x": 0.74, "y": 0.8548, "side": "bottom", "class": "power"}],
        "states": {"on": "on.svg"}, "default_state": "on",
        "behavior": {
            "kind": "source", "outputs": {"+": "DC+", "-": "DC-"}, "adjustable": True, "dc": True, "dc_volts": 24,
            "controls": [{"key": "voltage", "label": "Tegangan keluaran", "unit": "V", "min": 0, "max": 60, "default": 24, "live": True}],
            "meter": {"a": "+", "b": "-", "screen": [0.1, 0.09, 0.8, 0.27], "show": ["V"]},
            "wave": [0.12, 0.37, 0.76, 0.13],
        },
    })
    motor = copy.deepcopy(base)
    motor.update({
        # Photo from tools/sources/dc_motor_photo.png (supplied by the user), cropped to the motor.
        "id": "generic_motor_dc", "name": "DC Motor 24 V", "name_id": "Motor DC 24 V", "designator": "M",
        "category": "motors", "size_mm": {"width": 60.0, "height": 48.8}, "ratings": {"voltage_v": 24, "power_w": 60},
        "terminals": [{"id": "A1", "x": 0.036, "y": 0.32, "side": "left", "class": "power"},
                      {"id": "A2", "x": 0.328, "y": 0.045, "side": "top", "class": "power"}],
        "states": {"stopped": "generic_motor_dc__stopped.webp", "run_fwd": "generic_motor_dc__run_fwd.webp",
                   "run_rev": "generic_motor_dc__run_rev.webp"},
        "default_state": "stopped", "raster": True,
        "behavior": {
            "kind": "motor_dc", "load": {"a": "A1", "b": "A2", "volts": 24, "supply": "dc"},
            # A small pulley on the shaft tip, so the spin shows without hiding the motor's face.
            "rotor": {"cx": 0.934, "cy": 0.875, "r": 0.05, "style": "motor"},
            "controls": [{"key": "power_w", "label": "Daya", "unit": "W", "min": 5, "max": 2000, "default": 60}],
        },
        "loop_sounds": {"run_fwd": "motor_run_dc", "run_rev": "motor_run_dc"},
    })
    # Where a wire branches: made by clicking the middle of a wire while connecting, never from the library.
    junction = copy.deepcopy(base)
    junction.update({
        "id": "generic_junction", "name": "Junction", "name_id": "Titik sambung", "designator": "X",
        "category": "structural", "size_mm": {"width": 4.0, "height": 4.0}, "ratings": {},
        "terminals": [{"id": "J", "x": 0.5, "y": 0.5, "side": "center", "class": "power"}],
        "states": {"on": "on.svg"}, "default_state": "on",
        "behavior": {"kind": "junction", "controls": []},
        "loop_sounds": {},
    })
    return [supply, motor, junction]


def ladn22_devices():
    """A TeSys D LC1D09 with a LADN22 front block already fitted, and the LADN22 on its own, drawn in one style.

    The art was generated as a matched pair (assets/devices/schneider_lc1d09_ladn22__*.webp and
    schneider_ladn22__*.webp); terminal positions are measured from those pictures.
    """
    xs = [0.162, 0.390, 0.615, 0.840]
    def terminals(rows):
        return [
            {"id": tid, "x": xs[i], "y": y, "side": side, "class": cls}
            for (y, side, cls, ids) in rows
            for i, tid in enumerate(ids)
        ]
    combo = {
        "format": "starter-device/2",
        "id": "schneider_lc1d09_ladn22",
        "name": "Schneider TeSys D LC1D09 + LADN22",
        "name_id": "Schneider TeSys D LC1D09 + LADN22",
        "designator": "KM",
        "category": "contactors",
        "category_label": "Kontaktor",
        "size_mm": {"width": 45.0, "height": round(45.0 * 951 / 600, 1)},
        "ratings": {"rated_current_a": 9.0},
        "terminals": terminals([
            (0.159, "top", "power", ["1", "3", "5", "A1"]),
            (0.330, "top", "control", ["53", "61", "71", "83"]),
            (0.795, "bottom", "control", ["54", "62", "72", "84"]),
            (0.913, "bottom", "power", ["2", "4", "6", "A2"]),
        ]),
        "states": {"open": "schneider_lc1d09_ladn22__open.webp", "closed": "schneider_lc1d09_ladn22__closed.webp"},
        "default_state": "open",
        "behavior": {
            "controls": [],
            "kind": "coil",
            "coil": {"a": "A1", "b": "A2", "volts": 230, "supply": "ac"},
            "contacts": [
                {"a": "1", "b": "2", "closed": ["closed"]},
                {"a": "3", "b": "4", "closed": ["closed"]},
                {"a": "5", "b": "6", "closed": ["closed"]},
                {"a": "53", "b": "54", "closed": ["closed"]},
                {"a": "61", "b": "62", "closed": ["open"]},
                {"a": "71", "b": "72", "closed": ["open"]},
                {"a": "83", "b": "84", "closed": ["closed"]},
            ],
        },
        "sounds": {"open_to_closed": "contactor_close", "closed_to_open": "contactor_open"},
        "loop_sounds": {"closed": "contactor_hum"},
        "art": "device",
        "raster": True,
        "source": "generated",
        "group": "Kontaktor",
    }
    block = {
        "format": "starter-device/2",
        "id": "schneider_ladn22",
        "name": "Schneider LADN22 (TeSys D)",
        "name_id": "Schneider LADN22 (TeSys D)",
        "designator": "KA",
        "category": "contactors",
        "category_label": "Kontaktor",
        "size_mm": {"width": 45.0, "height": round(45.0 * 677 / 600, 1)},
        "ratings": {},
        "terminals": terminals([
            (0.187, "top", "control", ["53", "61", "71", "83"]),
            (0.842, "bottom", "control", ["54", "62", "72", "84"]),
        ]),
        "states": {"on": "schneider_ladn22__on.webp"},
        "default_state": "on",
        "behavior": {
            "controls": [],
            "kind": "switchgear",
            "contacts": [
                {"a": "53", "b": "54", "closed": ["on"]},
                {"a": "61", "b": "62", "closed": ["on"]},
                {"a": "71", "b": "72", "closed": ["on"]},
                {"a": "83", "b": "84", "closed": ["on"]},
            ],
        },
        "sounds": {},
        "loop_sounds": {},
        "art": "device",
        "raster": True,
        "source": "generated",
        "group": "Kontak bantu",
    }
    # The same LC1D09 without the block, drawn from the same picture. With the LADN22 clipped on, it takes the
    # combined picture, and the block sits exactly over the block in it.
    plain = dict(combo)
    plain.update({
        "id": "schneider_lc1d09",
        "name": "Schneider TeSys D LC1D09",
        "name_id": "Schneider TeSys D LC1D09",
        "terminals": terminals([(0.159, "top", "power", ["1", "3", "5", "A1"]), (0.913, "bottom", "power", ["2", "4", "6", "A2"])]) + [
            {"id": tid, "x": x, "y": y, "side": side, "class": "control"}
            for (y, side, ids) in [(0.331, "top", ["13", "21", "A1b"]), (0.800, "bottom", ["14", "22", "A2b"])]
            for x, tid in zip([0.392, 0.618, 0.846], ids)
        ],
        "states": {"open": "schneider_lc1d09__open.webp", "closed": "schneider_lc1d09__closed.webp"},
        "behavior": {
            "controls": [],
            "kind": "coil",
            "coil": {"a": "A1", "b": "A2", "volts": 230, "supply": "ac"},
            "contacts": [
                {"a": "1", "b": "2", "closed": ["closed"]},
                {"a": "3", "b": "4", "closed": ["closed"]},
                {"a": "5", "b": "6", "closed": ["closed"]},
                {"a": "13", "b": "14", "closed": ["closed"]},
                {"a": "21", "b": "22", "closed": ["open"]},
                # The coil terminals are doubled on the front: always joined.
                {"a": "A1", "b": "A1b", "closed": ["open", "closed"]},
                {"a": "A2", "b": "A2b", "closed": ["open", "closed"]},
            ],
            "aux_assembly": {"block": "schneider_ladn22", "art": "schneider_lc1d09_ladn22", "seat": [0.0, 0.196]},
        },
    })
    return [combo, block, plain]


def chint_f4_devices():
    """A CHINT NXC-32 drawn plain and with an F4-22 front block fitted, and the F4-22 on its own (lifted from the
    combined picture). Generated as a matched set; terminal positions are measured from the pictures."""
    width = 56.5
    height = round(width * 889 / 600, 1)

    def t(tid, x, y, side, cls):
        return {"id": tid, "x": x, "y": y, "side": side, "class": cls}

    own = [
        t("A1", 0.306, 0.063, "top", "control"), t("A2", 0.658, 0.063, "top", "control"),
        t("1", 0.157, 0.194, "top", "power"), t("3", 0.407, 0.194, "top", "power"), t("5", 0.658, 0.192, "top", "power"),
        t("2", 0.157, 0.804, "bottom", "power"), t("4", 0.407, 0.804, "bottom", "power"), t("6", 0.658, 0.804, "bottom", "power"),
        t("13", 0.879, 0.151, "top", "control"), t("21", 0.879, 0.252, "top", "control"),
        t("14", 0.874, 0.742, "bottom", "control"), t("22", 0.874, 0.843, "bottom", "control"),
    ]
    main = [
        {"a": "1", "b": "2", "closed": ["closed"]},
        {"a": "3", "b": "4", "closed": ["closed"]},
        {"a": "5", "b": "6", "closed": ["closed"]},
        {"a": "13", "b": "14", "closed": ["closed"]},
        {"a": "21", "b": "22", "closed": ["open"]},
    ]
    block_contacts = [
        {"a": "53", "b": "54", "closed": ["closed"]},
        {"a": "61", "b": "62", "closed": ["open"]},
        {"a": "71", "b": "72", "closed": ["open"]},
        {"a": "83", "b": "84", "closed": ["closed"]},
    ]
    xs = [0.220, 0.389, 0.556, 0.725]
    block_on_contactor = [t(tid, x, 0.353, "top", "control") for tid, x in zip(["53", "61", "71", "83"], xs)] + [
        t(tid, x, 0.661, "bottom", "control") for tid, x in zip(["54", "62", "72", "84"], xs)
    ]
    base = {
        "format": "starter-device/2",
        "designator": "KM",
        "category": "contactors",
        "category_label": "Kontaktor",
        "size_mm": {"width": width, "height": height},
        "ratings": {"rated_current_a": 32.0},
        "default_state": "open",
        "sounds": {"open_to_closed": "contactor_close", "closed_to_open": "contactor_open"},
        "loop_sounds": {"closed": "contactor_hum"},
        "art": "device",
        "raster": True,
        "source": "generated",
        "group": "Kontaktor",
    }
    coil = {"a": "A1", "b": "A2", "volts": 230, "supply": "ac"}
    plain = dict(base, id="chint_nxc32_f4", name="CHINT NXC-32 (siap F4-22)", name_id="CHINT NXC-32 (siap F4-22)", terminals=own,
                 states={"open": "chint_nxc32_f4__open.webp", "closed": "chint_nxc32_f4__closed.webp"},
                 behavior={"controls": [], "kind": "coil", "coil": coil, "contacts": main,
                           "aux_assembly": {"block": "chint_f4_22", "art": "chint_nxc32_f4_22", "seat": [0.124, 0.252]}})
    combo = dict(base, id="chint_nxc32_f4_22", name="CHINT NXC-32 + F4-22", name_id="CHINT NXC-32 + F4-22", terminals=own + block_on_contactor,
                 states={"open": "chint_nxc32_f4_22__open.webp", "closed": "chint_nxc32_f4_22__closed.webp"},
                 behavior={"controls": [], "kind": "coil", "coil": coil, "contacts": main + block_contacts})
    bx = [0.1406, 0.388, 0.6325, 0.880]
    block = {
        "format": "starter-device/2",
        "id": "chint_f4_22",
        "name": "CHINT F4-22",
        "name_id": "CHINT F4-22",
        "designator": "KA",
        "category": "contactors",
        "category_label": "Kontaktor",
        "size_mm": {"width": round(width * (0.807 - 0.124), 2), "height": round(height * (0.749 - 0.252), 2)},
        "ratings": {},
        "terminals": [t(tid, x, 0.203, "top", "control") for tid, x in zip(["53", "61", "71", "83"], bx)]
        + [t(tid, x, 0.823, "bottom", "control") for tid, x in zip(["54", "62", "72", "84"], bx)],
        "states": {"on": "chint_f4_22__on.webp"},
        "default_state": "on",
        "behavior": {"controls": [], "kind": "switchgear", "contacts": [dict(c, closed=["on"]) for c in block_contacts]},
        "sounds": {},
        "loop_sounds": {},
        "art": "device",
        "raster": True,
        "source": "generated",
        "group": "Kontak bantu",
    }
    return [plain, combo, block]


def battery_devices():
    """An ABC Alkaline AA cell and holders for two and four of them, in series.

    A holder gives 1.5 V per cell, but only with every slot filled; a cell put in backwards takes 1.5 V off. A loose
    cell is a 1.5 V source on its own. Each slot lists where it is and which end its + contact is at.
    """
    cell = {
        "format": "starter-device/2",
        "id": "abc_alkaline_aa",
        "name": "Baterai ABC Alkaline AA 1,5 V",
        "name_id": "Baterai ABC Alkaline AA 1,5 V",
        "designator": "GB",
        "category": "sources",
        "category_label": "Sumber",
        "size_mm": {"width": 50.5, "height": round(50.5 / 2.884, 1)},
        "ratings": {"voltage_v": 1.5},
        "terminals": [
            {"id": "+", "x": 0.985, "y": 0.5, "side": "right", "class": "power"},
            {"id": "-", "x": 0.012, "y": 0.5, "side": "left", "class": "power"},
        ],
        "states": {"on": "abc_alkaline_aa__on.webp"},
        "default_state": "on",
        "behavior": {"controls": [], "kind": "source", "outputs": {"+": "DC+", "-": "DC-"}, "dc": True, "dc_volts": 1.5,
                     "cell": True, "aux_mount": {"host": "Tempat baterai", "side": False}},
        "sounds": {}, "loop_sounds": {}, "art": "device", "raster": True, "source": "generated", "group": "Baterai",
    }

    def holder(n, width, aspect, rows, plus, terminals):
        return {
            "format": "starter-device/2",
            "id": f"battery_holder_{n}aa",
            "name": f"Tempat baterai {n}x AA",
            "name_id": f"Tempat baterai {n}x AA",
            "designator": "GB",
            "category": "sources",
            "category_label": "Sumber",
            "size_mm": {"width": width, "height": round(width * aspect, 1)},
            "ratings": {"voltage_v": 1.5 * n},
            "terminals": terminals,
            "states": {"on": f"battery_holder_{n}aa__on.webp"},
            "default_state": "on",
            "behavior": {
                "controls": [], "kind": "source", "outputs": {"+": "DC+", "-": "DC-"}, "dc": True, "dc_volts": 1.5 * n,
                "battery_slots": [{"x": 0.035, "y": y0, "w": 0.93, "h": y1 - y0, "plus": side} for (y0, y1), side in zip(rows, plus)],
                "battery_full_art": f"battery_holder_{n}aa__full.webp",
            },
            "sounds": {}, "loop_sounds": {}, "art": "device", "raster": True, "source": "generated", "group": "Tempat baterai",
        }

    two = holder(2, 59.4, 829 / 1503, [(0.063, 0.435), (0.467, 0.842)], ["right", "left"], [
        {"id": "+", "x": 0.965, "y": 0.249, "side": "right", "class": "power"},
        {"id": "-", "x": 0.965, "y": 0.655, "side": "right", "class": "power"},
    ])
    four = holder(4, 70.1, 1085 / 1423, [(0.048, 0.242), (0.266, 0.456), (0.484, 0.678), (0.698, 0.892)], ["left", "right", "left", "right"], [
        {"id": "+", "x": 0.962, "y": 0.795, "side": "right", "class": "power"},
        {"id": "-", "x": 0.962, "y": 0.145, "side": "right", "class": "power"},
    ])
    return [cell, two, four]


# Small DC loads for battery circuits, from existing parts at a lower rating.
LOW_VOLTAGE = [
    ("piloto_led_rojo_24vdc", "led_merah_3vdc", "Lampu LED merah 3 V DC", 3),
    ("piloto_led_verde_24vdc", "led_hijau_3vdc", "Lampu LED hijau 3 V DC", 3),
    ("siren_buzzer_24vdc", "buzzer_3vdc", "Buzzer 3 V DC", 3),
    ("generic_motor_dc", "dinamo_dc_3v", "Dinamo DC 3 V", 3),
    ("generic_motor_dc", "dinamo_dc_6v", "Dinamo DC 6 V", 6),
]


GROUP_OVERRIDES = {"dinamo_dc_3v": "Motor", "dinamo_dc_6v": "Motor"}


def low_voltage_devices(by_id):
    made = []
    for source, new_id, name, volts in LOW_VOLTAGE:
        if source not in by_id:
            continue
        dev = copy.deepcopy(by_id[source])
        dev["id"], dev["name"], dev["name_id"] = new_id, name, name
        for key in ("load", "coil"):
            if dev["behavior"].get(key):
                dev["behavior"][key] = {**dev["behavior"][key], "volts": volts, "supply": "dc"}
        if dev["behavior"].get("kind") == "load":
            # An LED or buzzer needs most of its voltage: a red LED starts at about 1.8 V, so one 1.5 V cell is not enough.
            dev["behavior"]["min_ratio"] = 0.6
        for state in list(dev["states"]) + ["preview"]:
            src, dst = DEVICES / f'{source}__{state}.webp', DEVICES / f'{new_id}__{state}.webp'
            if src.exists() and not dst.exists():
                shutil.copyfile(src, dst)
        dev["states"] = {state: f"{new_id}__{state}.webp" for state in dev["states"]}
        made.append(dev)
    return made


def resistor_devices(by_id):
    """The resistor and potentiometers become what they are: an adjustable resistance, and a divider with a wiper."""
    group = "Resistor dan potensiometer"
    out = []
    resistor = by_id.get("resistor_6_6kohm")
    if resistor:
        resistor["name"] = resistor["name_id"] = "Resistor"
        resistor["group"] = group
        resistor["behavior"] = {
            "kind": "resistor",
            "ohms": 6600,
            "watts": 0.25,
            "drawn": "resistor",
            "controls": [
                {"key": "resistance", "label": "Resistansi", "unit": "\u03a9", "min": 1, "max": 10000000, "default": 6600, "live": True, "scale": "log", "series": "E12"},
                {"key": "watts_rating", "label": "Rating daya", "unit": "W", "min": 0.125, "max": 10, "default": 0.25, "scale": "log", "series": "power"},
            ],
        }
        out.append(resistor)
    for pid, ohms in (("potenciometro_lineal_10kohm_2w", 10000), ("potenciometro_lineal_5kohm_2w", 5000)):
        pot = by_id.get(pid)
        if not pot:
            continue
        pot["group"] = group
        pot["behavior"] = {
            "kind": "potentiometer",
            "ohms": ohms,
            "watts": 2,
            "controls": [
                {"key": "position", "label": "Posisi wiper", "unit": "%", "min": 0, "max": 100, "default": 50, "live": True},
            ],
            # The dial on the photo: 0 at bottom left to 10 at bottom right. Turning it moves the wiper.
            "knob": {"cx": 0.5, "cy": 0.5, "r": 0.23, "min": 0, "max": 100, "control": "position"},
        }
        out.append(pot)
    return out


def protection(dev):
    """What protects against what, after the standard each kind of device is built to (see lib/sim/protection.dart).

    In and the curve are read from the product name where it gives them ("C16", "TMD125-1250"). Breaking capacities
    are the common value for the class (6 kA for MCBs to IEC 60898-1, 36 kA for MCCBs) unless the name says more;
    they are a stated assumption, to be checked against the maker's datasheet.
    """
    group = dev.get("group")
    behavior = dev["behavior"]
    name = dev.get("name", "")
    if group == "MCB":
        m = re.search(r"(?<![A-Za-z0-9])([BCD])(\d{1,3})(?![0-9A-Za-z])", name)
        curve = m.group(1) if m else dev["ratings"].get("curve", "C")
        if m:
            dev["ratings"]["rated_current_a"] = float(m.group(2))
        dev["ratings"]["curve"] = curve
        behavior["protection"] = {"type": "mcb", "curve": curve, "icn_ka": 6}
        _rated_control(behavior, dev["ratings"].get("rated_current_a", 16), 1, 125)
    elif group == "MCCB":
        m = re.search(r"TMD\s*(\d+)\s*-\s*(\d+)", name)
        rated = float(m.group(1)) if m else dev["ratings"].get("rated_current_a", 100)
        dev["ratings"]["rated_current_a"] = rated
        dev["ratings"].pop("curve", None)
        protection = {"type": "mccb", "icn_ka": 36}
        if m:
            protection["ii_a"] = float(m.group(2))
        behavior["protection"] = protection
        _rated_control(behavior, rated, 10, 1600)
        controls = [c for c in behavior.get("controls", []) if c["key"] != "ir_ratio"]
        controls.append({"key": "ir_ratio", "label": "Setelan Ir (x In)", "unit": "", "min": 0.7, "max": 1, "default": 1, "step": 0.05})
        behavior["controls"] = controls
    elif group == "MPCB":
        dev["ratings"].pop("curve", None)
        behavior["protection"] = {"type": "mpcb", "icn_ka": 50}
    elif group == "Overload relay (TOR)":
        behavior["protection"] = {"type": "overload"}
    elif group == "RCCB":
        m = re.search(r"(\d+)\s*ma", dev["id"])
        dev["ratings"].pop("curve", None)
        behavior["protection"] = {"type": "rcd", "ian_ma": float(m.group(1)) if m else 30}
        behavior["controls"] = [{"key": "ian_ma", "label": "Arus bocor trip (IΔn)", "unit": "mA", "min": 10, "max": 300, "default": float(m.group(1)) if m else 30}]
    elif group == "Relay proteksi fasa":
        # A monitoring relay: it watches the phases, it does not trip on current.
        behavior.pop("thermal", None)
        return
    else:
        return
    behavior.pop("thermal", None)


def _rated_control(behavior, rated, low, high):
    controls = [c for c in behavior.get("controls", []) if c["key"] != "rated_current_a"]
    controls.insert(0, {"key": "rated_current_a", "label": "Arus nominal In", "unit": "A", "min": low, "max": high, "default": rated, "series": "rated"})
    behavior["controls"] = controls


def reactive_devices():
    """An electrolytic capacitor and an inductor, drawn by the app from their value (no picture files)."""
    group = "Komponen pasif"
    base = {"category": "loads", "category_label": "Beban", "ratings": {}, "sounds": {}, "loop_sounds": {}, "art": "device", "raster": False, "group": group, "source": "buildwire"}
    capacitor = dict(base, **{
        "format": "starter-device/2", "id": "capacitor_electrolytic", "name": "Kapasitor elektrolit", "name_id": "Kapasitor elektrolit",
        "designator": "C", "size_mm": {"width": 14, "height": 26},
        "terminals": [
            {"id": "+", "x": 0.32, "y": 0.97, "side": "bottom", "class": "control"},
            {"id": "-", "x": 0.68, "y": 0.97, "side": "bottom", "class": "control"},
        ],
        "states": {"off": "", "charged": ""}, "default_state": "off",
        "behavior": {
            "kind": "capacitor", "drawn": "capacitor", "farads": 0.001, "volts": 63,
            "controls": [
                {"key": "capacitance_uf", "label": "Kapasitansi", "unit": "\u00b5F", "min": 1, "max": 100000, "default": 1000, "scale": "log", "series": "E12"},
                {"key": "voltage_rating", "label": "Rating tegangan", "unit": "V", "min": 6.3, "max": 450, "default": 63, "series": "capvolts"},
            ],
        },
    })
    inductor = dict(base, **{
        "format": "starter-device/2", "id": "inductor_choke", "name": "Induktor", "name_id": "Induktor",
        "designator": "L", "size_mm": {"width": 30, "height": 18},
        "terminals": [
            {"id": "1", "x": 0.03, "y": 0.5, "side": "left", "class": "control"},
            {"id": "2", "x": 0.97, "y": 0.5, "side": "right", "class": "control"},
        ],
        "states": {"off": "", "on": ""}, "default_state": "off",
        "behavior": {
            "kind": "inductor", "drawn": "inductor", "henries": 0.1, "ohms": 1,
            "controls": [
                {"key": "inductance_mh", "label": "Induktansi", "unit": "mH", "min": 0.1, "max": 10000, "default": 100, "scale": "log", "series": "E12"},
                {"key": "winding_ohms", "label": "Hambatan lilitan", "unit": "\u03a9", "min": 0.01, "max": 1000, "default": 1, "scale": "log"},
            ],
        },
    })
    return [capacitor, inductor]


def main():
    index = json.loads(INDEX.read_text(encoding="utf-8"))
    by_id = {dev["id"]: dev for dev in index}
    added = [dc_variant(by_id[src], new, name) for src, new, name in DC_VARIANTS if src in by_id] + generic_dc_devices(index) + zelio_devices() + ladn22_devices() + chint_f4_devices() + battery_devices() + reactive_devices()
    index = [dev for dev in index if dev["id"] not in {a["id"] for a in added}] + added
    by_id = {dev["id"]: dev for dev in index}
    low = low_voltage_devices(by_id)
    resistor_devices(by_id)
    index = [dev for dev in index if dev["id"] not in {d["id"] for d in low}] + low
    groups = extracted_groups()
    kept, removed = [], []
    for dev in index:
        is_old = dev["id"].startswith("generic_") and dev["art"] == "device" and not dev.get("raster")
        if is_old and dev["id"] not in KEEP_GENERIC:
            removed.append(dev)
            continue
        if dev["id"] in UPGRADES:
            upgrade(dev, UPGRADES[dev["id"]])
        if dev["art"] == "device":
            if dev["id"] in KEEP_GENERIC:
                dev["group"] = GENERIC_GROUP.get(dev["id"], "Sumber AC/DC")
            else:
                source = dev["id"].removesuffix("_24vdc").replace("rxm4ab2bd", "rxm4ab2p7").replace("logo_24rce", "logo_230rce")
                dev["group"] = groups.get(dev["id"], groups.get(source, dev.get("group") or dev.get("category_label") or dev["category"]))
        if dev.get("raster"):
            add_sounds(dev)
        glow_id = dev["id"].removesuffix("_24vdc")
        if glow_id in GLOW:
            dev["behavior"]["glow"] = GLOW[glow_id]
        add_display(dev)
        add_controls(dev)
        aux_block(dev)
        fix_contacts(dev)
        fix_busbar(dev)
        if dev["id"] in GROUP_OVERRIDES:
            dev["group"] = GROUP_OVERRIDES[dev["id"]]
        protection(dev)
        kept.append(dev)
    for dev in removed:
        for path in DEVICES.glob(f'{dev["id"]}__*'):
            path.unlink()
    INDEX.write_text(json.dumps(kept, ensure_ascii=False), encoding="utf-8")
    counts = {}
    for dev in kept:
        if "group" in dev:
            counts[dev["group"]] = counts.get(dev["group"], 0) + 1
    print(f"removed {len(removed)} old devices, kept {len(kept)} entries")
    for name in sorted(counts):
        print(f"  {name:32s} {counts[name]:4d}")


if __name__ == "__main__":
    main()
