import 'custom_device.dart';

/// A ready-made starting point in BuildDevice: terminals, sliders and a Sakti program that work together.
/// The longer programs are the examples shipped with Sakti (examples/device in the Sakti repository).
class DeviceExample {
  const DeviceExample(
    this.label,
    this.terminals,
    this.script, {
    this.controls = const [],
    this.screen = false,
    this.size = (40, 60),
    this.designator = 'X',
    this.note = '',
  });

  final String label;

  /// Id, x and y (fractions of the body), in the order they are listed.
  final List<(String, double, double)> terminals;
  final String script;

  /// Key, label, unit, min, max and starting value of each slider.
  final List<(String, String, String, double, double, double)> controls;
  final bool screen;

  /// Width and height in millimetres.
  final (double, double) size;
  final String designator;

  /// How to wire and use it, shown when the example is chosen.
  final String note;

  /// The example as a new device to save.
  CustomDeviceSpec toSpec({String? id}) => CustomDeviceSpec(
        id: id ?? CustomDeviceSpec.newId(),
        name: label,
        designator: designator,
        widthMm: size.$1,
        heightMm: size.$2,
        terminals: [for (final (tid, x, y) in terminals) CustomTerminal(tid, x, y)],
        controls: [for (final (key, text, unit, min, max, start) in controls) CustomControl(key, text, unit: unit, min: min, max: max, fallback: start)],
        script: script,
        screen: screen,
      );
}

const kDeviceExamples = <DeviceExample>[
  DeviceExample(
    'Saklar on/off',
    [('1', 0.5, 0.0625), ('2', 0.5, 0.9375)],
    '''# Klik untuk menyalakan dan mematikan.
keadaan: mati, nyala

saat diklik:
    jadi mati jika nyala selain itu nyala

sambung 1 ke 2 saat nyala
gambar ikut keadaan
''',
    designator: 'S',
    note: 'Pasang di jalur fasa seperti saklar biasa. Klik untuk menyalakan.',
  ),
  DeviceExample(
    'MCB 1 kutub',
    [('1', 0.5, 0.0625), ('2', 0.5, 0.9375)],
    '''# MCB: trip seketika saat hubung singkat, pelan saat beban lebih.
keadaan: mati, nyala, trip
tetap RATING = 10 A
simpan panas = 0

saat diklik:
    jika nyala: jadi mati
    selain itu:
        jadi nyala
        panas = 0

sambung 1 ke 2 saat nyala

I = arus 1-2
jika I > 5 * RATING:
    jadi trip
panas = batasi(panas + ((I / RATING) ^ 2 - 1) * nilai(dt), 0, 100)
jika panas > 30:
    jadi trip

gambar ikut keadaan
''',
    size: (17.5, 80),
    designator: 'Q',
    note: 'Fasa masuk di 1, beban di 2. Klik untuk menyalakan; trip saat beban lebih atau hubung singkat.',
  ),
  DeviceExample(
    'Relay koil 24 V DC',
    [('A1', 0.25, 0.0833), ('A2', 0.75, 0.0833), ('11', 0.25, 0.9167), ('12', 0.5, 0.9167), ('14', 0.75, 0.9167)],
    '''# Koil narik di atas 70 % tegangan, lepas di bawah 40 %.
keadaan: lepas, narik

V = tegangan A1-A2
jika V >= 16.8 V:
    jadi narik
atau jika V < 9.6 V:
    jadi lepas

sambung 11 ke 14 saat narik     # kontak NO
sambung 11 ke 12 saat lepas     # kontak NC
gambar ikut keadaan
''',
    designator: 'K',
    note: 'Koil di A1 (+24 V) dan A2 (0 V). Kontak COM 11, NC 12, NO 14.',
  ),
  DeviceExample(
    'Kontaktor 3 kutub',
    [
      ('A1', 0.125, 0.0556), ('1', 0.3125, 0.0556), ('3', 0.5, 0.0556), ('5', 0.6875, 0.0556), ('13', 0.875, 0.0556),
      ('A2', 0.125, 0.9444), ('2', 0.3125, 0.9444), ('4', 0.5, 0.9444), ('6', 0.6875, 0.9444), ('14', 0.875, 0.9444),
      ('21', 0.875, 0.3333), ('22', 0.875, 0.6667),
    ],
    '''# Kontaktor 3 kutub dengan kontak bantu 13-14 (NO) dan 21-22 (NC), koil 230 V AC di A1-A2.

keadaan: lepas, narik

# Koil menarik di atas 85 % tegangan nominal, dan baru melepas di bawah 60 % (histeresis, seperti aslinya).
jika tegangan A1-A2 >= 0.85 * 230 V:
    jadi narik
atau jika tegangan A1-A2 < 0.6 * 230 V:
    jadi lepas

sambung 1 ke 2 saat narik
sambung 3 ke 4 saat narik
sambung 5 ke 6 saat narik
sambung 13 ke 14 saat narik
sambung 21 ke 22 saat lepas

gambar ikut keadaan
''',
    size: (45, 80),
    designator: 'KM',
    note: 'Koil 230 V AC di A1-A2. Kontak utama 1-2, 3-4, 5-6; bantu NO 13-14, NC 21-22.',
  ),
  DeviceExample(
    'Timer tunda nyala',
    [('A1', 0.25, 0.0833), ('A2', 0.75, 0.0833), ('15', 0.25, 0.9167), ('16', 0.5, 0.9167), ('18', 0.75, 0.9167)],
    '''# Timer tunda nyala (on-delay): kontak 15-18 menutup setelah koil A1-A2 diberi tegangan selama waktu yang diatur.
# Waktunya diatur dengan dial "waktu" di badan timer (dalam detik).

keadaan: diam, menghitung, habis
simpan berjalan = 0 s

ada_tegangan = tegangan A1-A2 > 180 V

jika bukan ada_tegangan:
    jadi diam
    berjalan = 0 s
atau jika diam:
    jadi menghitung

jika menghitung:
    berjalan += dt
    jika berjalan >= slider "waktu" * 1 s:
        jadi habis

sambung 15 ke 18 saat habis
sambung 15 ke 16 saat bukan habis

sisa = batasi(slider "waktu" * 1 s - berjalan, 0 s, 1000 s)
tampil "{bulat(sisa, 1)}" di layar 1
gambar ikut keadaan
''',
    controls: [('waktu', 'Waktu', 's', 0, 60, 5)],
    screen: true,
    designator: 'KT',
    note: 'Koil 230 V AC di A1-A2. Kontak COM 15, NC 16, NO 18. Atur waktunya dengan slider.',
  ),
  DeviceExample(
    'Float switch (pelampung)',
    [('COM', 0.5, 0.9167), ('NO', 0.25, 0.9167), ('NC', 0.75, 0.9167)],
    '''# Float switch (pelampung) untuk tandon: kontak NO tersambung saat air penuh, NC saat air kurang.
# Level air diatur dengan slider "level" (0 sampai 100 %), dengan histeresis supaya pompa tidak hidup-mati terus.

keadaan: kurang, penuh
tetap ATAS = 90
tetap BAWAH = 30

level = slider "level"

jika level >= ATAS:
    jadi penuh
atau jika level <= BAWAH:
    jadi kurang

sambung COM ke NO saat penuh
sambung COM ke NC saat kurang

tampil "{bulat(level)} %" di layar 1
gambar ikut keadaan
''',
    controls: [('level', 'Level air', '%', 0, 100, 50)],
    screen: true,
    designator: 'LS',
    note: 'Pompa lewat NC (menyala saat air kurang). Geser slider level saat simulasi berjalan.',
  ),
  DeviceExample(
    'Lampu kedip',
    [('X1', 0.3, 0.9167), ('X2', 0.7, 0.9167)],
    '''# Lampu kedip (flasher) dengan dua mode: kedip pelan dan kedip cepat, diganti dengan klik.

keadaan: padam, terang
simpan cepat = salah

saat diklik:
    cepat = bukan cepat

setiap 250 ms:
    jika cepat:
        jadi terang jika padam selain itu padam

setiap 1 s:
    jika bukan cepat:
        jadi terang jika padam selain itu padam

ada_daya = tegangan X1-X2 > 20 V
jika bukan ada_daya:
    jadi padam

gambar ikut keadaan
''',
    size: (30, 40),
    designator: 'H',
    note: 'Beri tegangan di X1-X2. Klik untuk mengganti kedip pelan dan cepat. Pasang gambar untuk keadaan padam dan terang supaya kedipnya terlihat.',
  ),
  DeviceExample(
    'VFD (inverter)',
    [('L', 0.2, 0.0556), ('N', 0.4, 0.0556), ('RUN', 0.7, 0.0556), ('REV', 0.88, 0.0556), ('U', 0.3, 0.9444), ('V', 0.5, 0.9444), ('W', 0.7, 0.9444)],
    '''# VFD (inverter) sederhana: masukan L N 230 V, keluaran U V W 3 fasa dengan frekuensi yang naik dan turun perlahan.
# Terminal kontrol: RUN (jalan maju), REV (jalan mundur). Kecepatan diatur dengan slider "kecepatan" (0 sampai 50 Hz).

keadaan: diam, maju, mundur, gangguan
tetap PERCEPATAN = 10 Hz/s
tetap PERLAMBATAN = 15 Hz/s
simpan freq = 0 Hz

ada_daya = tegangan L-N > 180 V

jika bukan ada_daya:
    freq = 0 Hz
    jadi diam
atau jika bukan gangguan:
    target = slider "kecepatan" * 1 Hz
    jika masukan RUN dan bukan masukan REV:
        freq = ramp(freq, target, PERCEPATAN)
        jadi maju
    atau jika masukan REV dan bukan masukan RUN:
        freq = ramp(freq, target, PERCEPATAN)
        jadi mundur
    selain itu:
        freq = ramp(freq, 0 Hz, PERLAMBATAN)
        jika freq == 0 Hz:
            jadi diam

# V/f konstan: 400 V di 50 Hz.
volt = 400 V * freq / 50 Hz
jika mundur:
    keluarkan volt, freq di U W V
selain itu:
    keluarkan volt, freq di U V W

# Arus keluaran terlalu besar: gangguan, dan harus di-reset dengan klik.
jika arus U-V > 20 A:
    jadi gangguan
    freq = 0 Hz

saat diklik:
    jika gangguan:
        jadi diam

tampil "{bulat(freq, 1)}" di layar 1
tampil keadaan di layar 2
gambar ikut keadaan
''',
    controls: [('kecepatan', 'Kecepatan', 'Hz', 0, 50, 30)],
    screen: true,
    size: (60, 90),
    designator: 'VFD',
    note: 'Daya 230 V di L-N, motor 3 fasa di U V W. Beri fasa ke RUN untuk maju atau ke REV untuk mundur (lewat tombol atau saklar).',
  ),
  DeviceExample(
    'Soft starter',
    [('L1', 0.25, 0.0556), ('L2', 0.5, 0.0556), ('L3', 0.75, 0.0556), ('START', 0.5, 0.5), ('T1', 0.25, 0.9444), ('T2', 0.5, 0.9444), ('T3', 0.75, 0.9444)],
    '''# Soft starter: tegangan ke motor naik mengikuti kurva selama waktu start, lalu kontak bypass menutup.
# Masukan L1 L2 L3, keluaran T1 T2 T3, perintah start di terminal START.

keadaan: diam, start, jalan, stop
tetap WAKTU_START = 8 s
tetap WAKTU_STOP = 4 s
simpan t = 0 s

# Kurva tegangan start: mulai 30 %, naik cepat lalu melandai, sampai 100 %.
tetap KURVA = [[0 s, 30], [2 s, 55], [5 s, 85], [8 s, 100]]

perintah = masukan START

jika perintah dan (diam atau stop):
    jadi start
    t = 0 s
atau jika bukan perintah dan (start atau jalan):
    jadi stop
    t = 0 s

jika start:
    t += dt
    persen = interpolasi(KURVA, t)
    jika t >= WAKTU_START:
        jadi jalan
atau jika jalan:
    persen = 100
atau jika stop:
    t += dt
    persen = batasi(100 - nilai(t / WAKTU_STOP) * 100, 0, 100)
    jika t >= WAKTU_STOP:
        jadi diam
selain itu:
    persen = 0

jika jalan:
    # Bypass: keluaran tersambung langsung ke masukan.
    sambung L1 ke T1
    sambung L2 ke T2
    sambung L3 ke T3
selain itu:
    sambung L1 ke T1 saat salah
    sambung L2 ke T2 saat salah
    sambung L3 ke T3 saat salah
    jika persen > 0:
        keluarkan 400 V * persen / 100, 50 Hz di T1 T2 T3

tampil "{bulat(persen)} %" di layar 1
gambar ikut keadaan
''',
    screen: true,
    size: (55, 90),
    designator: 'SS',
    note: 'Tiga fasa masuk di L1 L2 L3, motor di T1 T2 T3. Beri fasa ke START untuk mulai; lepas untuk stop pelan.',
  ),
  DeviceExample(
    'Pengendali suhu PID',
    [('OUT1', 0.35, 0.9167), ('OUT2', 0.65, 0.9167)],
    '''# Pengendali suhu PID dengan model pemanas di dalamnya.
# Setpoint diatur dengan slider "setpoint" (derajat Celsius). Keluaran: relay SSR di terminal OUT1-OUT2 dengan PWM.

simpan pengatur = PID(4, 0.2, 1, min = 0, max = 100)
simpan suhu = 25            # model: suhu air di dalam tangki
simpan fase = 0 s           # posisi di dalam siklus PWM
tetap SIKLUS = 2 s

setpoint = slider "setpoint"
daya_persen = pengatur.hitung(setpoint, suhu)

# PWM: SSR menyala sebagian dari setiap siklus 2 detik, sebanding daya_persen.
fase = (fase + dt) mod SIKLUS
ssr_nyala = fase < SIKLUS * daya_persen / 100
sambung OUT1 ke OUT2 saat ssr_nyala

# Model tangki: dipanaskan sebanding daya, mendingin sebanding selisih dengan suhu ruangan.
suhu = suhu + (daya_persen * 0.02 - (suhu - 25) * 0.01) * nilai(dt)

tampil "PV {bulat(suhu, 1)}" di layar 1
tampil "SV {bulat(setpoint, 1)}" di layar 2
''',
    controls: [('setpoint', 'Setpoint', '°C', 25, 100, 60)],
    screen: true,
    size: (48, 48),
    designator: 'TC',
    note: 'OUT1-OUT2 adalah kontak SSR: pasang di jalur pemanas atau lampu. Layar menunjukkan suhu terukur (PV).',
  ),
];
