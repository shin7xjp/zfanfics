import 'package:flutter/material.dart';
import '../theme.dart';

class TutorialDialog extends StatefulWidget {
  const TutorialDialog({super.key});

  @override
  State<TutorialDialog> createState() => _TutorialDialogState();
}

class _TutorialDialogState extends State<TutorialDialog> {
  int _step = 0;

  static const _slides = [
    (
      icon: Icons.library_books_outlined,
      title: 'Welcome to ZFanfics',
      body: 'Your quiet novel-writing studio. All your novels, chapters, and writing-time stats live right on your Dashboard.',
    ),
    (
      icon: Icons.edit_note_rounded,
      title: 'Distraction-Free & Offline',
      body: 'Write chapters in warm serif typography. Even without internet, your drafts are cached locally and sync automatically when you reconnect.',
    ),
    (
      icon: Icons.people_outline,
      title: 'Characters, Worldbuilding & Notes',
      body: 'Keep character dossiers, locations, lore, and plot notes organized inside each novel workspace.',
    ),
    (
      icon: Icons.share_outlined,
      title: 'Share & Review',
      body: 'Open any novel’s Details tab to preview your book, export it (TXT, Markdown, HTML, JSON), or generate a timed preview link for editors.',
    ),
    (
      icon: Icons.laptop_mac_outlined,
      title: 'Write on Desktop Too',
      body: 'Need a break from your phone? Sign in at app.zfanfics.fun on any browser — everything stays in sync.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final slide = _slides[_step];
    final isLast = _step == _slides.length - 1;

    return AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(slide.icon, size: 28, color: AppColors.primaryLight),
          ),
          const SizedBox(height: 16),
          Text(
            slide.title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            slide.body,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13,
              height: 1.5,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(
              _slides.length,
              (i) => Container(
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: i == _step ? 18 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: i == _step ? AppColors.primaryLight : AppColors.border,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Skip'),
        ),
        ElevatedButton(
          onPressed: () {
            if (isLast) {
              Navigator.pop(context);
            } else {
              setState(() => _step++);
            }
          },
          child: Text(isLast ? 'Get Started' : 'Next'),
        ),
      ],
    );
  }
}

