/// Punycode, RFC 3492: how a host with letters outside a-z travels. Browsers
/// report "münchen.de" as "xn--mnchen-3ya.de", and the server takes no other
/// form.
library;

const _base = 36, _tMin = 1, _tMax = 26, _skew = 38, _damp = 700;
const _firstBias = 72, _firstCode = 128;
const _prefix = 'xn--';

/// [host] with each label that needs it in its "xn--" form.
String asciiHost(String host) => _isAscii(host)
    ? host
    : host
          // The full stops of Chinese and Japanese keyboards.
          .replaceAll(RegExp('[\u3002\uff0e\uff61]'), '.')
          .split('.')
          .map((label) => _isAscii(label) ? label : '$_prefix${_encode(label)}')
          .join('.');

/// [host] with its "xn--" labels as people write them. One that is not valid
/// stays as it is.
String readableHost(String host) => !host.contains(_prefix)
    ? host
    : host
          .split('.')
          .map(
            (label) => label.startsWith(_prefix)
                ? _decode(label.substring(_prefix.length)) ?? label
                : label,
          )
          .join('.');

bool _isAscii(String text) => text.codeUnits.every((unit) => unit < 128);

int _threshold(int k, int bias) => (k - bias).clamp(_tMin, _tMax);

int _adapt(int delta, int points, {required bool first}) {
  var rest = first ? delta ~/ _damp : delta ~/ 2;
  rest += rest ~/ points;
  var k = 0;
  while (rest > (_base - _tMin) * _tMax ~/ 2) {
    rest ~/= _base - _tMin;
    k += _base;
  }
  return k + (_base - _tMin + 1) * rest ~/ (rest + _skew);
}

String _encode(String label) {
  final input = label.runes.toList();
  final basic = input.where((code) => code < _firstCode).toList();
  final out = StringBuffer(String.fromCharCodes(basic));
  if (basic.isNotEmpty) out.write('-');
  void digit(int value) =>
      out.writeCharCode(value < 26 ? 0x61 + value : 0x30 + value - 26);
  var n = _firstCode, delta = 0, bias = _firstBias, done = basic.length;
  while (done < input.length) {
    final next = input
        .where((code) => code >= n)
        .reduce((a, b) => a < b ? a : b);
    delta += (next - n) * (done + 1);
    n = next;
    for (final code in input) {
      if (code < n) delta++;
      if (code != n) continue;
      var q = delta;
      for (var k = _base; ; k += _base) {
        final t = _threshold(k, bias);
        if (q < t) break;
        digit(t + (q - t) % (_base - t));
        q = (q - t) ~/ (_base - t);
      }
      digit(q);
      bias = _adapt(delta, done + 1, first: done == basic.length);
      delta = 0;
      done++;
    }
    delta++;
    n++;
  }
  return out.toString();
}

String? _decode(String text) {
  if (text.isEmpty) return null;
  final dash = text.lastIndexOf('-');
  final out = dash > 0 ? text.substring(0, dash).runes.toList() : <int>[];
  var n = _firstCode, i = 0, bias = _firstBias;
  final first = out.length;
  for (var at = dash > 0 ? dash + 1 : 0; at < text.length;) {
    final start = i;
    for (var k = _base, weight = 1; ; k += _base) {
      if (at >= text.length) return null;
      final unit = text.codeUnitAt(at++);
      final digit = unit >= 0x61 && unit <= 0x7a
          ? unit - 0x61
          : unit >= 0x30 && unit <= 0x39
          ? unit - 0x30 + 26
          : -1;
      if (digit < 0) return null;
      i += digit * weight;
      if (i > 0x7fffffff) return null;
      final t = _threshold(k, bias);
      if (digit < t) break;
      weight *= _base - t;
    }
    final length = out.length + 1;
    bias = _adapt(i - start, length, first: out.length == first);
    n += i ~/ length;
    i %= length;
    if (n < _firstCode || n > 0x10ffff || (n >= 0xd800 && n <= 0xdfff)) {
      return null;
    }
    out.insert(i++, n);
  }
  return String.fromCharCodes(out);
}
