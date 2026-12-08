import 'package:flutter/services.dart';
import 'package:simple_wake_on_lan/constants.dart';

class CustomSeparatorFormatter extends TextInputFormatter {
  final String separators;
  final bool allowPasteWithoutFormatting;
  final RegExp allowedInput;

  String preferredSeparator;

  final bool autoSeparate;

  CustomSeparatorFormatter(
      {this.separators = "",
      this.allowPasteWithoutFormatting = true,
      this.autoSeparate = true,
      required this.allowedInput,
      this.preferredSeparator = ""});

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    //assert(autoSeparate == false || separator!.length == 1);
    final int currentLength = oldValue.text.length;
    final int inputLength = newValue.text.length;
    final String inputText = newValue.text;

    // // if an separator already exists in the input, set it as preferred separator
    // if (inputLength != 0) {
    //   for (int i = 0; i < separators.length; i++) {
    //     if (inputText.contains(separators.substring(i, i + 1))) {
    //       preferredSeparator = separators.substring(i, i + 1);
    //       break;
    //     }
    //   }
    // }

    // if something longer than 1 char is pasted, just return it (allows copy paste)
    if (allowPasteWithoutFormatting && inputLength > currentLength + 1) {
      return newValue;
    }

    // user inputs one char
    if (inputLength == currentLength + 1) {
      // if input is separator, set preferred separator to this separator and return old value
      if (separators.contains(inputText.substring(inputLength - 1))) {
        preferredSeparator = inputText.substring(inputLength - 1);
        // replace every occurrence of any separator with preferred separator
        final String newText = oldValue.text
            .replaceAll(RegExp('[$separators]'), preferredSeparator);
        return TextEditingValue(
          text: newText,
          selection: TextSelection.collapsed(
            offset: oldValue.selection.end,
          ),
        );
      }

      // check if current input is valid
      if (!allowedInput.hasMatch(inputText)) {
        return oldValue;
      }

      // add separator automatically if necessary as next char
      if (autoSeparate) {
        if (allowedInput.hasMatch('$inputText$preferredSeparator')) {
          return TextEditingValue(
            text: '$inputText$preferredSeparator',
            selection: TextSelection.collapsed(
              offset: newValue.selection.end + 1,
            ),
          );
        }
        for (int i = 0; i < separators.length; i++) {
          if (allowedInput
              .hasMatch('$inputText${separators.substring(i, i + 1)}')) {
            return TextEditingValue(
              text: '$inputText$separators',
              selection: TextSelection.collapsed(
                offset: newValue.selection.end + 1,
              ),
            );
          }
        }
      }
    }
    // user delete chars
    else if (inputLength == currentLength - 1) {
      // delete char before separator automatically if user deletes separator
      if (autoSeparate &&
          currentLength > 1 &&
          oldValue.text.substring(currentLength - 1) == preferredSeparator) {
        final selectionIndex = newValue.selection.end - 1;
        return TextEditingValue(
          text: newValue.text.substring(0, newValue.text.length - 1),
          selection: TextSelection.collapsed(
            offset: selectionIndex,
          ),
        );
      }
    }

    // input is valid and no separator is needed or has to be removed
    return newValue;
  }
}

class MACAddressFormatter extends CustomSeparatorFormatter {
  MACAddressFormatter({bool allowPasteWithoutFormatting = true})
      : super(
          separators: ':-',
          preferredSeparator: ':',
          allowPasteWithoutFormatting: allowPasteWithoutFormatting,
          allowedInput: RegExp(AppConstants.macSubStringValidationRegex),
        );

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    var input = newValue.text;
    var selection = newValue.selection;
    final insertedLength = _insertedLength(oldValue, newValue);

    // Removing a separator should also remove the preceding digit rather
    // than immediately inserting the separator again.
    if (oldValue.text.length == input.length + 1) {
      final prefixLength = _commonPrefixLength(oldValue.text, input);
      if (prefixLength < oldValue.text.length &&
          ':-'.contains(oldValue.text[prefixLength]) &&
          oldValue.text.substring(prefixLength + 1) ==
              input.substring(prefixLength)) {
        final digitIndex = prefixLength - 1;
        if (digitIndex >= 0 && _isHexDigit(input[digitIndex])) {
          input = input.replaceRange(digitIndex, digitIndex + 1, '');
          selection = _shiftSelection(selection, digitIndex);
        }
      }
    }

    final String formatted;
    if (insertedLength > 1) {
      if (!RegExp(AppConstants.macValidationRegex).hasMatch(input)) {
        return oldValue;
      }
      formatted = normalizeMacAddress(input);
    } else {
      final parsed = _parsePartialMacAddress(input);
      if (parsed == null) {
        // A single digit inserted or deleted in the middle temporarily shifts
        // the existing separators away from their new group boundaries.
        if (!_isSingleDigitMiddleEdit(oldValue, newValue)) {
          return oldValue;
        }
        formatted = _formatMacDigits(input.replaceAll(RegExp(r'[:-]'), ''));
      } else {
        formatted = _formatMacDigits(parsed.digits);
      }
    }
    return TextEditingValue(
      text: formatted,
      selection: TextSelection(
        baseOffset: _formattedOffset(input, selection.baseOffset),
        extentOffset: _formattedOffset(input, selection.extentOffset),
        affinity: selection.affinity,
        isDirectional: selection.isDirectional,
      ),
      composing: TextRange.empty,
    );
  }
}

/// Returns valid MAC addresses in the colon-separated representation used by
/// storage and Wake-on-LAN, leaving invalid values untouched for validation.
String normalizeMacAddress(String value) {
  if (!RegExp(AppConstants.macValidationRegex).hasMatch(value)) {
    return value;
  }
  return _formatMacDigits(value.replaceAll(RegExp(r'[^0-9A-Fa-f]'), ''));
}

class _ParsedMacAddress {
  final String digits;

  const _ParsedMacAddress(this.digits);
}

_ParsedMacAddress? _parsePartialMacAddress(String value) {
  final digits = StringBuffer();
  String? separator;
  var afterSeparator = false;

  for (final character in value.split('')) {
    if (_isHexDigit(character)) {
      if (digits.length == 12) {
        return null;
      }
      digits.write(character);
      afterSeparator = false;
    } else if (character == ':' || character == '-') {
      if ((separator != null && separator != character) ||
          (digits.length > 0 && digits.length.isOdd) ||
          digits.isEmpty ||
          digits.length >= 12 ||
          afterSeparator) {
        return null;
      }
      separator = character;
      afterSeparator = true;
    } else {
      return null;
    }
  }

  return _ParsedMacAddress(digits.toString());
}

bool _isHexDigit(String character) =>
    RegExp(r'^[0-9A-Fa-f]$').hasMatch(character);

String _formatMacDigits(String digits) {
  final formatted = StringBuffer();
  for (var index = 0; index < digits.length; index++) {
    if (index > 0 && index.isEven) {
      formatted.write(':');
    }
    formatted.write(digits[index]);
  }
  if (digits.length.isEven && digits.isNotEmpty && digits.length < 12) {
    formatted.write(':');
  }
  return formatted.toString();
}

int _formattedOffset(String input, int offset) {
  final safeOffset = offset.clamp(0, input.length).toInt();
  final digitsBeforeOffset = input
      .substring(0, safeOffset)
      .replaceAll(RegExp(r'[^0-9A-Fa-f]'), '')
      .length;
  var separatorsBeforeOffset =
      digitsBeforeOffset == 12 ? 5 : digitsBeforeOffset ~/ 2;
  if (safeOffset < input.length &&
      ':-.'.contains(input[safeOffset]) &&
      digitsBeforeOffset.isEven) {
    separatorsBeforeOffset--;
  }
  return digitsBeforeOffset + separatorsBeforeOffset;
}

int _commonPrefixLength(String first, String second) {
  var index = 0;
  while (index < first.length &&
      index < second.length &&
      first[index] == second[index]) {
    index++;
  }
  return index;
}

int _insertedLength(TextEditingValue oldValue, TextEditingValue newValue) {
  final oldText = oldValue.text;
  final newText = newValue.text;
  final selection = oldValue.selection;
  if (selection.isValid && selection.end <= oldText.length) {
    final prefix = oldText.substring(0, selection.start);
    final suffix = oldText.substring(selection.end);
    if (newText.length >= prefix.length + suffix.length &&
        newText.startsWith(prefix) &&
        newText.endsWith(suffix)) {
      return newText.length - prefix.length - suffix.length;
    }
  }

  final prefixLength = _commonPrefixLength(oldText, newText);
  var suffixLength = 0;
  while (suffixLength < oldText.length - prefixLength &&
      suffixLength < newText.length - prefixLength &&
      oldText[oldText.length - suffixLength - 1] ==
          newText[newText.length - suffixLength - 1]) {
    suffixLength++;
  }
  return newText.length - prefixLength - suffixLength;
}

bool _isSingleDigitMiddleEdit(
    TextEditingValue oldValue, TextEditingValue newValue) {
  if (_parsePartialMacAddress(oldValue.text) == null) {
    return false;
  }
  final oldText = oldValue.text;
  final newText = newValue.text;
  final prefixLength = _commonPrefixLength(oldText, newText);
  if (newText.length == oldText.length + 1 &&
      prefixLength < newText.length &&
      _isHexDigit(newText[prefixLength]) &&
      oldText.substring(prefixLength) == newText.substring(prefixLength + 1)) {
    return _parsePartialMacAddress(newText.replaceAll(RegExp(r'[:-]'), '')) !=
        null;
  }
  return oldText.length == newText.length + 1 &&
      prefixLength < oldText.length &&
      _isHexDigit(oldText[prefixLength]) &&
      oldText.substring(prefixLength + 1) == newText.substring(prefixLength);
}

TextSelection _shiftSelection(TextSelection selection, int removedIndex) {
  int shift(int offset) => offset > removedIndex ? offset - 1 : offset;
  return TextSelection(
    baseOffset: shift(selection.baseOffset),
    extentOffset: shift(selection.extentOffset),
    affinity: selection.affinity,
    isDirectional: selection.isDirectional,
  );
}

class IPAddressFormatter extends CustomSeparatorFormatter {
  IPAddressFormatter({bool allowPasteWithoutFormatting = true})
      : super(
          allowPasteWithoutFormatting: allowPasteWithoutFormatting,
          allowedInput: RegExp(AppConstants.ipSubStringValidationRegex),
          autoSeparate: false,
        );
}
