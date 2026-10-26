import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../constants/app_colors.dart';

/// A UX-friendly duration input widget that accepts free-text duration.
class DurationInput extends StatefulWidget {
  const DurationInput({
    super.key,
    this.initialHours,
    required this.onChanged,
    this.labelText,
    this.isTripleHours = false,
  });

  final double? initialHours;
  final ValueChanged<double> onChanged;
  final String? labelText;

  /// Kept for existing callers. Duration input now allows up to 999 hours.
  final bool isTripleHours;

  @override
  State<DurationInput> createState() => _DurationInputState();
}

class _DurationInputState extends State<DurationInput> {
  late final TextEditingController _ctrl;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: _formatHours(widget.initialHours));
    _focusNode = FocusNode()..addListener(_handleFocusChange);
  }

  @override
  void didUpdateWidget(DurationInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialHours != oldWidget.initialHours && !_focusNode.hasFocus) {
      final nextText = _formatHours(widget.initialHours);
      if (_ctrl.text != nextText) {
        _ctrl.text = nextText;
        _ctrl.selection = TextSelection.collapsed(offset: nextText.length);
      }
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_handleFocusChange);
    _focusNode.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  int get _maxHours => 999;

  String get _placeholder => '000:00';

  String _formatHours(double? value) {
    final totalHours = value ?? 0.0;
    if (totalHours <= 0) return '';
    final totalMinutes = (totalHours * 60).round().clamp(
      0,
      _maxHours * 60 + 59,
    );
    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;
    final hourText = hours >= 100
        ? hours.toString().padLeft(3, '0')
        : hours.toString().padLeft(2, '0');
    return '$hourText:${minutes.toString().padLeft(2, '0')}';
  }

  double? _parseDuration(String value) {
    final raw = value.trim().replaceAll(',', '.');
    if (raw.isEmpty) return null;

    if (raw.contains(':')) {
      final parts = raw.split(':');
      final hours = int.tryParse(parts.first.replaceAll(RegExp(r'[^0-9]'), ''));
      final minuteText = parts.length > 1
          ? parts[1].replaceAll(RegExp(r'[^0-9]'), '')
          : '';
      final minutes = minuteText.isEmpty ? 0 : int.tryParse(minuteText);
      if (hours == null || minutes == null) return null;
      return hours.clamp(0, _maxHours) + (minutes.clamp(0, 59) / 60.0);
    }

    final decimal = double.tryParse(raw);
    if (decimal != null && raw.contains('.')) {
      return decimal.clamp(0, _maxHours.toDouble());
    }

    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return null;
    final hours = int.tryParse(digits) ?? 0;
    return hours.clamp(0, _maxHours).toDouble();
  }

  String _normalizeText(String value) {
    final parsed = _parseDuration(value);
    if (parsed == null || parsed <= 0) return '';
    return _formatHours(parsed);
  }

  void _handleFocusChange() {
    if (!_focusNode.hasFocus) {
      _commitText();
    }
  }

  void _commitText() {
    final normalized = _normalizeText(_ctrl.text);
    if (_ctrl.text != normalized) {
      _ctrl.text = normalized;
      _ctrl.selection = TextSelection.collapsed(offset: normalized.length);
    }
    widget.onChanged(_parseDuration(normalized) ?? 0.0);
  }

  void _notify(String value) {
    widget.onChanged(_parseDuration(value) ?? 0.0);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.labelText != null) ...[
          Text(
            widget.labelText!,
            style: TextStyle(
              fontSize: 12,
              color: AppColors.textMuted,
              fontWeight: FontWeight.w500,
            ),
          ),
          SizedBox(height: 8),
        ],
        TextField(
          controller: _ctrl,
          focusNode: _focusNode,
          keyboardType: TextInputType.text,
          textAlign: TextAlign.center,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9:.,]')),
            LengthLimitingTextInputFormatter(6),
          ],
          style: TextStyle(
            color: AppColors.textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.2,
          ),
          decoration: InputDecoration(
            hintText: _placeholder,
            helperText: 'Ketik 10 untuk 10:00, atau 10:30',
            helperStyle: TextStyle(color: AppColors.textMuted, fontSize: 11),
            suffixText: 'jam',
            suffixStyle: TextStyle(color: AppColors.textMuted, fontSize: 12),
            filled: true,
            fillColor: AppColors.surfaceInput,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: AppColors.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: AppColors.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: AppColors.gold),
            ),
            contentPadding: EdgeInsets.symmetric(vertical: 12, horizontal: 14),
          ),
          onChanged: _notify,
          onEditingComplete: () {
            _commitText();
            FocusScope.of(context).unfocus();
          },
          onTapOutside: (_) {
            _commitText();
            FocusScope.of(context).unfocus();
          },
        ),
      ],
    );
  }
}
