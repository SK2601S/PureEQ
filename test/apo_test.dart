// Tests for the Equalizer APO config text handling (no files touched).

import 'package:flutter_test/flutter_test.dart';
import 'package:pure_eq/models/eq_band.dart';
import 'package:pure_eq/models/eq_filter.dart';
import 'package:pure_eq/services/apo_service.dart';

void main() {
  const peaceConfig = 'Include: peace.txt\r\n';

  group('connect / disconnect', () {
    test('takes over from Peace and can give control back exactly', () {
      final connected = ApoConfig.connect(peaceConfig);
      expect(ApoConfig.otherActiveIncludes(connected), isEmpty);
      expect(connected, contains('Include: sk-eq.txt'));
      expect(ApoConfig.switchedOffIncludes(connected), ['peace.txt']);

      final restored = ApoConfig.disconnect(connected);
      expect(restored, peaceConfig);
      expect(ApoConfig.otherActiveIncludes(restored), ['peace.txt']);
    });

    test('include line is plain: Equalizer APO has no end-of-line comments',
        () {
      final connected = ApoConfig.connect(peaceConfig);
      final include = connected
          .split('\r\n')
          .singleWhere((l) => l.startsWith('Include: sk-eq'));
      expect(include, 'Include: sk-eq.txt');
    });

    test('repairs the broken line written by 1.2.0', () {
      const broken = 'Include: sk-eq.txt  # SK EQ\r\n';
      expect(ApoConfig.connect(broken),
          '# SK EQ: managed automatically\r\nInclude: sk-eq.txt\r\n');
    });

    test('connecting twice changes nothing', () {
      final once = ApoConfig.connect(peaceConfig);
      expect(ApoConfig.connect(once), once);
    });

    test('keeps unrelated lines (filters, comments) untouched', () {
      const config = '# my notes\r\nPreamp: -3 dB\r\nInclude: peace.txt\r\n';
      final connected = ApoConfig.connect(config);
      expect(connected, startsWith('# my notes\r\nPreamp: -3 dB\r\n'));
      expect(ApoConfig.disconnect(connected), config);
    });

    test('a config Peace re-enabled itself is taken over again', () {
      final connected = ApoConfig.connect(peaceConfig);
      final peaceAgain = '${connected}Include: peace.txt\r\n';
      expect(ApoConfig.otherActiveIncludes(ApoConfig.connect(peaceAgain)),
          isEmpty);
    });
  });

  group('render', () {
    test('flat file when bypassed (EQ off / A/B "B")', () {
      final text = ApoConfig.render([const EqBand(frequency: 1000, gain: 6)],
          processing: false);
      expect(text, contains('Preamp: 0 dB'));
      expect(text, isNot(contains('Filter')));
    });

    test('one filter line per band, with headroom', () {
      final text = ApoConfig.render([
        const EqBand(frequency: 62.5, gain: 6, q: 1.41),
        const EqBand(frequency: 1250, gain: -3, q: 4),
        bassShelf(2),
        trebleShelf(-1.5),
      ], processing: true);
      final lines = text.split('\n');
      final preamp =
          double.parse(RegExp(r'Preamp: (-?[\d.]+) dB').firstMatch(text)![1]!);
      expect(preamp, lessThan(-6)); // bell + bass shelf overlap
      expect(lines, contains('Filter: ON PK Fc 62.5 Hz Gain 6.0 dB Q 1.41'));
      expect(lines, contains('Filter: ON PK Fc 1250 Hz Gain -3.0 dB Q 4.00'));
      expect(lines, contains('Filter: ON LS Fc 300 Hz Gain 2.0 dB Q 0.50'));
      expect(lines, contains('Filter: ON HS Fc 3300 Hz Gain -1.5 dB Q 0.50'));
    });
  });
}
