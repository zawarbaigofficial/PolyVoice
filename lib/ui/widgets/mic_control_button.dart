import 'package:material_ui/material_ui.dart';

import '../../models/translation_models.dart';
import '../glass_theme.dart';

class MicControlButton extends StatelessWidget {
  const MicControlButton({
    super.key,
    required this.turnState,
    required this.inputMode,
    required this.soundLevel,
    required this.sourceLang,
    required this.canUseVoice,
    required this.engineReady,
    required this.onTapMic,
    required this.onLongPressStart,
    required this.onLongPressEnd,
    required this.onToggleInputMode,
    required this.onToggleKeyboard,
    required this.isKeyboardOpen,
  });

  final ConversationTurnState turnState;
  final VoiceInputMode inputMode;
  final double soundLevel;
  final AppLanguage sourceLang;
  final bool canUseVoice;
  final bool engineReady;
  final VoidCallback onTapMic;
  final VoidCallback onLongPressStart;
  final VoidCallback onLongPressEnd;
  final VoidCallback onToggleInputMode;
  final VoidCallback onToggleKeyboard;
  final bool isKeyboardOpen;

  @override
  Widget build(BuildContext context) {
    final bool isListening = turnState == ConversationTurnState.listening;
    final bool isTranslating = turnState == ConversationTurnState.translating;
    final bool isSpeaking = turnState == ConversationTurnState.speaking;

    final Color orbColor = switch (turnState) {
      ConversationTurnState.listening => PolyVoiceTheme.coralAlert,
      ConversationTurnState.translating => PolyVoiceTheme.softViolet,
      ConversationTurnState.speaking => PolyVoiceTheme.tealGlow,
      ConversationTurnState.error => PolyVoiceTheme.amberWarn,
      ConversationTurnState.idle => canUseVoice && engineReady
          ? PolyVoiceTheme.cyanAccent
          : PolyVoiceTheme.textMuted,
    };

    final String statusLabel = switch (turnState) {
      ConversationTurnState.listening => inputMode == VoiceInputMode.pushToTalk
          ? 'Listening (${sourceLang.englishName}) — tap or release to translate'
          : 'Listening (${sourceLang.englishName})...',
      ConversationTurnState.translating => 'Translating...',
      ConversationTurnState.speaking => 'Speaking translation — tap to stop',
      ConversationTurnState.error => 'Tap mic to try again or type below',
      ConversationTurnState.idle => !engineReady
          ? 'Download language pack to start'
          : canUseVoice
              ? (inputMode == VoiceInputMode.autoTurn
                  ? 'Tap to start Auto-Turn conversation'
                  : 'Tap or hold to speak (${sourceLang.englishName})')
              : 'Voice input unavailable — use Type',
    };

    final double pulseScale = isListening ? 1.0 + (soundLevel * 0.28) : 1.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          statusLabel,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: PolyVoiceTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _SideActionButton(
              icon: isKeyboardOpen
                  ? Icons.keyboard_hide_rounded
                  : Icons.keyboard_rounded,
              label: isKeyboardOpen ? 'Hide' : 'Type',
              active: isKeyboardOpen,
              onTap: onToggleKeyboard,
            ),
            const SizedBox(width: 24),
            GestureDetector(
              onTap: onTapMic,
              onLongPressStart: (_) => onLongPressStart(),
              onLongPressEnd: (_) => onLongPressEnd(),
              child: AnimatedScale(
                scale: pulseScale,
                duration: const Duration(milliseconds: 110),
                child: Container(
                  width: 82,
                  height: 82,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        orbColor.withValues(alpha: 0.92),
                        orbColor.withValues(alpha: 0.58),
                      ],
                    ),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.45),
                      width: 1.6,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: orbColor.withValues(alpha: isListening ? 0.55 : 0.3),
                        blurRadius: isListening ? 28 : 18,
                        spreadRadius: isListening ? 4 : 0,
                      ),
                    ],
                  ),
                  child: Center(
                    child: isTranslating
                        ? const SizedBox(
                            width: 30,
                            height: 30,
                            child: CircularProgressIndicator(
                              strokeWidth: 3,
                              color: PolyVoiceTheme.deepNight,
                            ),
                          )
                        : Icon(
                            isListening
                                ? Icons.stop_rounded
                                : isSpeaking
                                    ? Icons.volume_up_rounded
                                    : Icons.mic_rounded,
                            size: 36,
                            color: PolyVoiceTheme.deepNight,
                          ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 24),
            _SideActionButton(
              icon: inputMode == VoiceInputMode.autoTurn
                  ? Icons.autorenew_rounded
                  : Icons.touch_app_rounded,
              label: inputMode == VoiceInputMode.autoTurn
                  ? 'Auto-Turn'
                  : 'Push-Talk',
              active: inputMode == VoiceInputMode.autoTurn,
              onTap: onToggleInputMode,
            ),
          ],
        ),
      ],
    );
  }
}

class _SideActionButton extends StatelessWidget {
  const _SideActionButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        width: 78,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: active
              ? PolyVoiceTheme.tealGlow.withValues(alpha: 0.18)
              : Colors.white.withValues(alpha: 0.08),
          border: Border.all(
            color: active
                ? PolyVoiceTheme.tealGlow.withValues(alpha: 0.5)
                : Colors.white.withValues(alpha: 0.16),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 22,
              color: active
                  ? PolyVoiceTheme.tealGlow
                  : PolyVoiceTheme.textPrimary,
            ),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: active
                    ? PolyVoiceTheme.tealGlow
                    : PolyVoiceTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
