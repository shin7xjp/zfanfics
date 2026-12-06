import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme.dart';

class ZFanficsLogo extends StatelessWidget {
  final bool compact;
  final double fontSize;

  const ZFanficsLogo({
    super.key,
    this.compact = false,
    this.fontSize = 20,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          'Z',
          style: GoogleFonts.lora(
            fontSize: fontSize,
            fontWeight: FontWeight.w700,
            fontStyle: FontStyle.italic,
            color: AppColors.primaryLight,
            letterSpacing: -0.5,
          ),
        ),
        Text(
          compact ? 'F' : 'Fanfics',
          style: GoogleFonts.lora(
            fontSize: fontSize,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
            letterSpacing: -0.6,
          ),
        ),
        const SizedBox(width: 2),
        Container(
          width: fontSize * 0.22,
          height: fontSize * 0.22,
          decoration: const BoxDecoration(
            color: AppColors.accent,
            shape: BoxShape.circle,
          ),
        ),
      ],
    );
  }
}

