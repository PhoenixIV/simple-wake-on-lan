import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_wake_on_lan/services/form_input_formatters.dart';

void main() {
  group('MACAddressFormatter', () {
    final formatter = MACAddressFormatter();

    TextEditingValue format(String input, {String oldText = ''}) {
      return formatter.formatEditUpdate(
        TextEditingValue(
          text: oldText,
          selection: TextSelection.collapsed(offset: oldText.length),
        ),
        TextEditingValue(
          text: input,
          selection: TextSelection.collapsed(offset: input.length),
        ),
      );
    }

    test('normalizes pasted colon, hyphen, unseparated, and dotted addresses',
        () {
      for (final input in [
        '00:11:22:33:44:55',
        '00-11-22-33-44-55',
        '001122334455',
        '0011.2233.4455',
      ]) {
        final value = format(input);
        expect(value.text, '00:11:22:33:44:55');
        expect(value.selection.extentOffset, value.text.length);
      }
    });

    test('rejects malformed pasted addresses without changing prior input', () {
      const oldText = 'AA:BB:';
      for (final input in [
        '00:11-22:33:44:55',
        '0:11:22:33:44:55',
        '00:11:22:33:44',
        '00:11:22:33:44:5G',
        '00112233445566',
        '0011:22334455',
        '0011-22334455',
        '0011.22334455',
        '001.12233.4455',
        '0011.2233:4455',
      ]) {
        expect(format(input, oldText: oldText).text, oldText);
      }
    });

    test('validates a paste replacing a longer selection', () {
      const oldValue = TextEditingValue(
        text: 'AA:BB:CC:DD:EE:FF',
        selection: TextSelection(baseOffset: 0, extentOffset: 17),
      );
      for (final input in [
        '0011:22334455',
        '00:11:22:33:44',
        '0011.22334455',
      ]) {
        expect(
          formatter.formatEditUpdate(
            oldValue,
            TextEditingValue(
              text: input,
              selection: TextSelection.collapsed(offset: input.length),
            ),
          ),
          oldValue,
        );
      }

      final valid = formatter.formatEditUpdate(
        oldValue,
        const TextEditingValue(
          text: '0011.2233.4455',
          selection: TextSelection.collapsed(offset: 14),
        ),
      );
      expect(valid.text, '00:11:22:33:44:55');
      expect(valid.selection.extentOffset, 17);
    });

    test('accepts a pasted selection when the resulting address is valid', () {
      final value = formatter.formatEditUpdate(
        const TextEditingValue(
          text: '00:11:22:33:44:55',
          selection: TextSelection(baseOffset: 3, extentOffset: 8),
        ),
        const TextEditingValue(
          text: '00:AB:CD:33:44:55',
          selection: TextSelection.collapsed(offset: 8),
        ),
      );
      expect(value.text, '00:AB:CD:33:44:55');
      expect(value.selection.extentOffset, 8);
    });

    test('preserves single-character replacement in the middle', () {
      final value = formatter.formatEditUpdate(
        const TextEditingValue(
          text: '00:11:22:33:44:55',
          selection: TextSelection(baseOffset: 4, extentOffset: 5),
        ),
        const TextEditingValue(
          text: '00:1A:22:33:44:55',
          selection: TextSelection.collapsed(offset: 5),
        ),
      );
      expect(value.text, '00:1A:22:33:44:55');
      expect(value.selection.extentOffset, 5);
    });

    test('reflows separators after a single middle insertion or deletion', () {
      final deleted = formatter.formatEditUpdate(
        const TextEditingValue(
          text: '00:11:22:33:44:55',
          selection: TextSelection.collapsed(offset: 5),
        ),
        const TextEditingValue(
          text: '00:1:22:33:44:55',
          selection: TextSelection.collapsed(offset: 4),
        ),
      );
      expect(deleted.text, '00:12:23:34:45:5');
      expect(deleted.selection.extentOffset, 4);

      final inserted = formatter.formatEditUpdate(
        deleted.copyWith(selection: const TextSelection.collapsed(offset: 4)),
        const TextEditingValue(
          text: '00:1A2:23:34:45:5',
          selection: TextSelection.collapsed(offset: 5),
        ),
      );
      expect(inserted.text, '00:1A:22:33:44:55');
      expect(inserted.selection.extentOffset, 6);
    });

    test('adds separators while typing and preserves cursor position', () {
      var value = format('A');
      expect(value.text, 'A');

      value = formatter.formatEditUpdate(
        value,
        const TextEditingValue(
          text: 'AA',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      expect(value.text, 'AA:');
      expect(value.selection.extentOffset, 3);

      value = formatter.formatEditUpdate(
        value,
        const TextEditingValue(
          text: 'AA:B',
          selection: TextSelection.collapsed(offset: 4),
        ),
      );
      expect(value.text, 'AA:B');
      expect(value.selection.extentOffset, 4);

      value = formatter.formatEditUpdate(
        value,
        const TextEditingValue(
          text: 'AA:BB',
          selection: TextSelection.collapsed(offset: 5),
        ),
      );
      expect(value.text, 'AA:BB:');
      expect(value.selection.extentOffset, 6);
    });

    test('preserves a cursor immediately before an existing separator', () {
      final value = formatter.formatEditUpdate(
        TextEditingValue.empty,
        const TextEditingValue(
          text: '00:11:22:33:44:55',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );

      expect(value.text, '00:11:22:33:44:55');
      expect(value.selection.extentOffset, 2);
    });

    test('deleting an auto-inserted separator also deletes its preceding digit',
        () {
      final value = formatter.formatEditUpdate(
        const TextEditingValue(
          text: 'AA:BB:',
          selection: TextSelection.collapsed(offset: 6),
        ),
        const TextEditingValue(
          text: 'AA:BB',
          selection: TextSelection.collapsed(offset: 5),
        ),
      );

      expect(value.text, 'AA:B');
      expect(value.selection.extentOffset, 4);
    });
  });

  test('normalizes only valid addresses for device submission', () {
    expect(normalizeMacAddress('00-11-22-33-44-55'), '00:11:22:33:44:55');
    expect(normalizeMacAddress('001122334455'), '00:11:22:33:44:55');
    expect(normalizeMacAddress('0011.2233.4455'), '00:11:22:33:44:55');
    expect(normalizeMacAddress('0011:22334455'), '0011:22334455');
    expect(normalizeMacAddress('invalid'), 'invalid');
  });
}
