import 'package:material_ui/material_ui.dart';

import '../../models/translation_models.dart';
import '../glass_theme.dart';
import 'glass_card.dart';

class LanguageSelectorBar extends StatelessWidget {
  const LanguageSelectorBar({
    super.key,
    required this.sourceLang,
    required this.targetLang,
    required this.voiceSupport,
    required this.onSelectSource,
    required this.onSelectTarget,
    required this.onSwap,
    this.disabled = false,
  });

  final AppLanguage sourceLang;
  final AppLanguage targetLang;
  final Map<AppLanguage, LanguageVoiceSupport> voiceSupport;
  final ValueChanged<AppLanguage> onSelectSource;
  final ValueChanged<AppLanguage> onSelectTarget;
  final VoidCallback onSwap;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      borderRadius: 24,
      child: Row(
        children: [
          Expanded(
            child: _LanguagePill(
              label: 'From',
              language: sourceLang,
              support: voiceSupport[sourceLang],
              accent: PolyVoiceTheme.cyanAccent,
              onTap: disabled
                  ? null
                  : () => _openLanguagePicker(
                        context,
                        title: 'Speak or type in',
                        selected: sourceLang,
                        onSelected: onSelectSource,
                      ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Tooltip(
              message: 'Swap languages',
              child: InkWell(
                onTap: disabled ? null : onSwap,
                borderRadius: BorderRadius.circular(18),
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.12),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.22),
                    ),
                  ),
                  child: const Icon(
                    Icons.swap_horiz_rounded,
                    color: PolyVoiceTheme.textPrimary,
                    size: 24,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: _LanguagePill(
              label: 'To',
              language: targetLang,
              support: voiceSupport[targetLang],
              accent: PolyVoiceTheme.tealGlow,
              onTap: disabled
                  ? null
                  : () => _openLanguagePicker(
                        context,
                        title: 'Translate into',
                        selected: targetLang,
                        onSelected: onSelectTarget,
                      ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openLanguagePicker(
    BuildContext context, {
    required String title,
    required AppLanguage selected,
    required ValueChanged<AppLanguage> onSelected,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: GlassCard(
            borderRadius: 28,
            blurSigma: 26,
            tintColor: const Color(0xFF16223D).withValues(alpha: 0.72),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                for (final lang in AppLanguage.values)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _LanguageOptionTile(
                      language: lang,
                      isSelected: lang == selected,
                      support: voiceSupport[lang],
                      onTap: () {
                        Navigator.of(ctx).pop();
                        onSelected(lang);
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _LanguagePill extends StatelessWidget {
  const _LanguagePill({
    required this.label,
    required this.language,
    required this.support,
    required this.accent,
    this.onTap,
  });

  final String label;
  final AppLanguage language;
  final LanguageVoiceSupport? support;
  final Color accent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: accent.withValues(alpha: 0.11),
            border: Border.all(color: accent.withValues(alpha: 0.28)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text(
                    label.toUpperCase(),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                      color: accent,
                    ),
                  ),
                  const Spacer(),
                  if (support != null)
                    Icon(
                      support!.sttAvailable || support!.ttsAvailable
                          ? Icons.graphic_eq_rounded
                          : Icons.keyboard_rounded,
                      size: 13,
                      color: PolyVoiceTheme.textMuted,
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      language.englishName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: PolyVoiceTheme.textPrimary,
                      ),
                    ),
                  ),
                  const Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: PolyVoiceTheme.textSecondary,
                  ),
                ],
              ),
              Text(
                language.nativeName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textDirection: language.textDirection,
                style: const TextStyle(
                  fontSize: 12,
                  color: PolyVoiceTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LanguageOptionTile extends StatelessWidget {
  const _LanguageOptionTile({
    required this.language,
    required this.isSelected,
    required this.support,
    required this.onTap,
  });

  final AppLanguage language;
  final bool isSelected;
  final LanguageVoiceSupport? support;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final sttOk = support?.sttAvailable ?? false;
    final ttsOk = support?.ttsAvailable ?? false;

    String voiceNote;
    if (sttOk && ttsOk) {
      voiceNote = 'Voice input & audio playback ready';
    } else if (ttsOk) {
      voiceNote = 'Text input + audio playback';
    } else if (sttOk) {
      voiceNote = 'Voice input + text translation';
    } else {
      voiceNote = 'Text translation ready';
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: isSelected
                ? PolyVoiceTheme.cyanAccent.withValues(alpha: 0.16)
                : Colors.white.withValues(alpha: 0.05),
            border: Border.all(
              color: isSelected
                  ? PolyVoiceTheme.cyanAccent.withValues(alpha: 0.6)
                  : Colors.white.withValues(alpha: 0.1),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: Colors.white.withValues(alpha: 0.1),
                ),
                child: Text(
                  language.shortTag,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          language.englishName,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          language.nativeName,
                          textDirection: language.textDirection,
                          style: const TextStyle(
                            fontSize: 14,
                            color: PolyVoiceTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      voiceNote,
                      style: const TextStyle(
                        fontSize: 12,
                        color: PolyVoiceTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (isSelected)
                const Icon(
                  Icons.check_circle_rounded,
                  color: PolyVoiceTheme.cyanAccent,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
