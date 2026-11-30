/// What a device programmed in Sakti decided in one simulation step, for the solver to use.
///
/// Kept free of the Sakti package so the solver only sees plain data.
class ScriptOutput {
  const ScriptOutput(this.terminals, this.volts, this.hertz);

  /// One terminal (a DC positive or an AC line), two (+ and -, or line and neutral), three (U V W) or four (U V W N).
  final List<String> terminals;

  /// DC volts (negative swaps the polarity), or AC volts: line to neutral on one or two terminals, line to line on three or four.
  final double volts;

  /// 0 for DC.
  final double hertz;
}

class ScriptFrame {
  const ScriptFrame({this.state, this.closed = const {}, this.outputs = const [], this.screens = const {}, this.picture, this.error});

  /// The program's current state, or null when it declares none.
  final String? state;

  /// Terminal pairs joined in this step.
  final Set<(String, String)> closed;

  final List<ScriptOutput> outputs;
  final Map<int, String> screens;
  final String? picture;

  /// Set when the program failed; the device then stays as it was.
  final String? error;
}
