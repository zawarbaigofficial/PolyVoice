import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/translation_models.dart';
import '../../services/m2m100_onnx_service.dart';
import '../../services/model_download_service.dart';
import '../../services/voice_io_service.dart';
import '../glass_theme.dart';
import 'widgets/glass_card.dart';
import 'widgets/language_selector_bar.dart';
import 'widgets/mic_control_button.dart';
import 'widgets/setup_sheet.dart';

class ConversationScreen extends StatefulWidget {
  const ConversationScreen({
    super.key,
    required this.downloadService,
    required this.onnxService,
    required this.voiceService,
    required this.onEnsureEngineLoaded,
    required this.onSaveLanguages,
  });

  final ModelDownloadService downloadService;
  final M2M100OnnxService onnxService;
  final VoiceIoService voiceService;
  final Future<void> Function() onEnsureEngineLoaded;
  final Future<void> Function(AppLanguage source, AppLanguage target)
      onSaveLanguages;

  @override
  State<ConversationScreen> createState() => _ConversationScreenState();
}

class _ConversationScreenState extends State<ConversationScreen> {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  bool _keyboardOpen = false;
  int _lastMessageCount = 0;

  @override
  void dispose() {
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _openSetupSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => SetupSheet(
        downloadService: widget.downloadService,
        onnxService: widget.onnxService,
        voiceService: widget.voiceService,
        onEnsureEngineLoaded: widget.onEnsureEngineLoaded,
      ),
    );
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  Future<void> _submitTypedMessage() async {
    final text = _textController.text.trim();
    if (text.isEmpty) return;

    if (!widget.onnxService.isReady) {
      _openSetupSheet();
      return;
    }

    _textController.clear();
    await widget.voiceService.submitTypedText(text);
  }

  Future<void> _handlePrimaryMicTap() async {
    if (!widget.onnxService.isReady) {
      _openSetupSheet();
      return;
    }

    final state = widget.voiceService.turnState;
    if (state == ConversationTurnState.listening) {
      await widget.voiceService.stopListeningAndTranslate();
    } else if (state == ConversationTurnState.speaking) {
      await widget.voiceService.stopSpeaking();
    } else if (state == ConversationTurnState.translating) {
      return;
    } else {
      await widget.voiceService.startListening();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.downloadService,
        widget.onnxService,
        widget.voiceService,
      ]),
      builder: (context, _) {
        final voice = widget.voiceService;
        final download = widget.downloadService.snapshot;
        final engineReady = widget.onnxService.isReady;

        if (voice.messages.length != _lastMessageCount) {
          _lastMessageCount = voice.messages.length;
          _scrollToBottom();
        }

        return Scaffold(
          resizeToAvoidBottomInset: true,
          body: PolyVoiceGlassBackdrop(
            child: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 920),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                    child: Column(
                      children: [
                        _buildTopHeader(download, engineReady),
                        const SizedBox(height: 10),
                        LanguageSelectorBar(
                          sourceLang: voice.sourceLang,
                          targetLang: voice.targetLang,
                          voiceSupport: voice.voiceSupport,
                          disabled: voice.turnState ==
                                  ConversationTurnState.translating ||
                              voice.turnState == ConversationTurnState.listening,
                          onSelectSource: (lang) {
                            voice.setSourceLanguage(lang);
                            unawaited(
                              widget.onSaveLanguages(
                                voice.sourceLang,
                                voice.targetLang,
                              ),
                            );
                          },
                          onSelectTarget: (lang) {
                            voice.setTargetLanguage(lang);
                            unawaited(
                              widget.onSaveLanguages(
                                voice.sourceLang,
                                voice.targetLang,
                              ),
                            );
                          },
                          onSwap: () {
                            voice.swapLanguages();
                            unawaited(
                              widget.onSaveLanguages(
                                voice.sourceLang,
                                voice.targetLang,
                              ),
                            );
                          },
                        ),
                        if (!engineReady) ...[
                          const SizedBox(height: 10),
                          _buildSetupBanner(download),
                        ],
                        const SizedBox(height: 10),
                        Expanded(
                          child: voice.faceToFaceMode
                              ? _buildFaceToFaceSplit(voice, engineReady)
                              : _buildConversationFeed(voice, engineReady),
                        ),
                        if (voice.liveTranscript.isNotEmpty ||
                            voice.lastError != null ||
                            voice.statusNote != null) ...[
                          const SizedBox(height: 8),
                          _buildLiveStatusStrip(voice),
                        ],
                        if (_keyboardOpen || !voice.canUseVoiceForCurrentSource) ...[
                          const SizedBox(height: 8),
                          _buildTextComposer(voice, engineReady),
                        ],
                        const SizedBox(height: 10),
                        MicControlButton(
                          turnState: voice.turnState,
                          inputMode: voice.inputMode,
                          soundLevel: voice.soundLevel,
                          sourceLang: voice.sourceLang,
                          canUseVoice: voice.canUseVoiceForCurrentSource,
                          engineReady: engineReady,
                          onTapMic: _handlePrimaryMicTap,
                          onLongPressStart: () {
                            if (voice.inputMode == VoiceInputMode.pushToTalk &&
                                voice.turnState == ConversationTurnState.idle) {
                              unawaited(_handlePrimaryMicTap());
                            }
                          },
                          onLongPressEnd: () {
                            if (voice.inputMode == VoiceInputMode.pushToTalk &&
                                voice.turnState ==
                                    ConversationTurnState.listening) {
                              unawaited(voice.stopListeningAndTranslate());
                            }
                          },
                          onToggleInputMode: () {
                            voice.setInputMode(
                              voice.inputMode == VoiceInputMode.pushToTalk
                                  ? VoiceInputMode.autoTurn
                                  : VoiceInputMode.pushToTalk,
                            );
                          },
                          onToggleKeyboard: () {
                            setState(() => _keyboardOpen = !_keyboardOpen);
                          },
                          isKeyboardOpen:
                              _keyboardOpen || !voice.canUseVoiceForCurrentSource,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTopHeader(DownloadProgressSnapshot download, bool engineReady) {
    final voice = widget.voiceService;
    final bool isDownloading =
        download.state == EngineReadinessState.downloading ||
            download.state == EngineReadinessState.verifying;

    return Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            gradient: const LinearGradient(
              colors: [PolyVoiceTheme.cyanAccent, PolyVoiceTheme.tealGlow],
            ),
          ),
          child: const Icon(
            Icons.translate_rounded,
            color: PolyVoiceTheme.deepNight,
            size: 22,
          ),
        ),
        const SizedBox(width: 10),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'PolyVoice Glass',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.2,
                ),
              ),
              Text(
                'Live Voice & Text Translator',
                style: TextStyle(
                  fontSize: 12,
                  color: PolyVoiceTheme.textMuted,
                ),
              ),
            ],
          ),
        ),
        Tooltip(
          message: voice.faceToFaceMode
              ? 'Switch to standard chat view'
              : 'Face-to-Face split view',
          child: _HeaderIconPill(
            icon: Icons.screen_rotation_alt_rounded,
            label: 'Split',
            active: voice.faceToFaceMode,
            onTap: () => voice.setFaceToFaceMode(!voice.faceToFaceMode),
          ),
        ),
        const SizedBox(width: 8),
        if (voice.messages.isNotEmpty) ...[
          Tooltip(
            message: 'Clear conversation',
            child: _HeaderIconPill(
              icon: Icons.delete_sweep_rounded,
              onTap: voice.clearConversation,
            ),
          ),
          const SizedBox(width: 8),
        ],
        Tooltip(
          message: 'Language pack & voice setup',
          child: _HeaderIconPill(
            icon: engineReady
                ? Icons.check_circle_outline_rounded
                : isDownloading
                    ? Icons.downloading_rounded
                    : Icons.cloud_download_outlined,
            accent: engineReady
                ? PolyVoiceTheme.tealGlow
                : PolyVoiceTheme.amberWarn,
            onTap: _openSetupSheet,
          ),
        ),
      ],
    );
  }

  Widget _buildSetupBanner(DownloadProgressSnapshot snap) {
    final bool isDownloading =
        snap.state == EngineReadinessState.downloading ||
            snap.state == EngineReadinessState.verifying;
    final bool isLoading = widget.onnxService.isLoading;

    String title;
    if (isLoading) {
      title = 'Preparing offline translator...';
    } else if (isDownloading) {
      title =
          '${snap.statusMessage ?? 'Downloading language pack'} (${(snap.fraction * 100).round()}%)';
    } else if (snap.state == EngineReadinessState.ready) {
      title = 'Language pack downloaded — tap to activate';
    } else {
      title = 'One-time offline language pack needed to translate';
    }

    return GlassCard(
      onTap: _openSetupSheet,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      borderRadius: 18,
      tintColor: PolyVoiceTheme.cyanAccent.withValues(alpha: 0.14),
      borderColor: PolyVoiceTheme.cyanAccent.withValues(alpha: 0.35),
      child: Row(
        children: [
          if (isLoading || isDownloading)
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2.4),
            )
          else
            const Icon(
              Icons.download_for_offline_rounded,
              color: PolyVoiceTheme.cyanAccent,
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const Text(
            'Setup',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: PolyVoiceTheme.cyanAccent,
            ),
          ),
          const SizedBox(width: 4),
          const Icon(
            Icons.chevron_right_rounded,
            size: 18,
            color: PolyVoiceTheme.cyanAccent,
          ),
        ],
      ),
    );
  }

  Widget _buildConversationFeed(VoiceIoService voice, bool engineReady) {
    if (voice.messages.isEmpty) {
      return _buildEmptyState(voice, engineReady);
    }

    return ListView.separated(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: voice.messages.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final msg = voice.messages[index];
        return _MessageGlassBubble(
          message: msg,
          onReplay: () => voice.replayMessageAudio(msg),
          onCopy: () {
            Clipboard.setData(ClipboardData(text: msg.translatedText));
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Translation copied')),
            );
          },
        );
      },
    );
  }

  Widget _buildEmptyState(VoiceIoService voice, bool engineReady) {
    final samples = voice.sourceLang.samplePhrases;
    return Center(
      child: SingleChildScrollView(
        child: GlassCard(
          padding: const EdgeInsets.all(20),
          borderRadius: 26,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.record_voice_over_rounded,
                size: 40,
                color: PolyVoiceTheme.cyanAccent.withValues(alpha: 0.9),
              ),
              const SizedBox(height: 10),
              Text(
                'Ready to translate ${voice.sourceLang.englishName} → ${voice.targetLang.englishName}',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Tap the microphone to speak, or try a quick phrase below.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: PolyVoiceTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final phrase in samples)
                    ActionChip(
                      backgroundColor: Colors.white.withValues(alpha: 0.09),
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.18),
                      ),
                      label: Text(
                        phrase,
                        textDirection: voice.sourceLang.textDirection,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: PolyVoiceTheme.textPrimary,
                        ),
                      ),
                      onPressed: () {
                        if (!engineReady) {
                          _openSetupSheet();
                          return;
                        }
                        unawaited(voice.submitTypedText(phrase));
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Face-to-Face split mode: top panel rotated 180° for the partner sitting
  /// across from you; bottom panel upright for you.
  Widget _buildFaceToFaceSplit(VoiceIoService voice, bool engineReady) {
    final latest = voice.messages.isNotEmpty ? voice.messages.last : null;

    return Column(
      children: [
        Expanded(
          child: RotatedBox(
            quarterTurns: 2,
            child: _FaceToFaceHalf(
              speakerLanguage: voice.targetLang,
              listeningLanguage: voice.sourceLang,
              latestMessage: latest,
              isPartnerSide: true,
              isBusy: voice.turnState == ConversationTurnState.listening ||
                  voice.turnState == ConversationTurnState.translating,
              onSpeakTap: () {
                if (!engineReady) {
                  _openSetupSheet();
                  return;
                }
                unawaited(voice.startListening(speakerSide: SpeakerSide.partner));
              },
              onReplay: latest == null
                  ? null
                  : () => voice.replayMessageAudio(latest),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: _FaceToFaceHalf(
            speakerLanguage: voice.sourceLang,
            listeningLanguage: voice.targetLang,
            latestMessage: latest,
            isPartnerSide: false,
            isBusy: voice.turnState == ConversationTurnState.listening ||
                voice.turnState == ConversationTurnState.translating,
            onSpeakTap: () {
              if (!engineReady) {
                _openSetupSheet();
                return;
              }
              unawaited(voice.startListening(speakerSide: SpeakerSide.primary));
            },
            onReplay:
                latest == null ? null : () => voice.replayMessageAudio(latest),
          ),
        ),
      ],
    );
  }

  Widget _buildLiveStatusStrip(VoiceIoService voice) {
    final isError = voice.lastError != null;
    final text = voice.liveTranscript.isNotEmpty
        ? voice.liveTranscript
        : (voice.lastError ?? voice.statusNote ?? '');

    return GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      borderRadius: 16,
      tintColor: isError
          ? PolyVoiceTheme.coralAlert.withValues(alpha: 0.16)
          : Colors.white.withValues(alpha: 0.08),
      borderColor: isError
          ? PolyVoiceTheme.coralAlert.withValues(alpha: 0.4)
          : Colors.white.withValues(alpha: 0.16),
      child: Row(
        children: [
          Icon(
            isError
                ? Icons.info_outline_rounded
                : voice.liveTranscript.isNotEmpty
                    ? Icons.graphic_eq_rounded
                    : Icons.notifications_none_rounded,
            size: 18,
            color: isError
                ? PolyVoiceTheme.coralAlert
                : PolyVoiceTheme.cyanAccent,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              textDirection: voice.liveTranscript.isNotEmpty
                  ? voice.sourceLang.textDirection
                  : TextDirection.ltr,
              style: const TextStyle(fontSize: 13),
            ),
          ),
          if (voice.turnState == ConversationTurnState.listening)
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: voice.cancelActiveTurn,
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
        ],
      ),
    );
  }

  Widget _buildTextComposer(VoiceIoService voice, bool engineReady) {
    return GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      borderRadius: 20,
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _textController,
              textDirection: voice.sourceLang.textDirection,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _submitTypedMessage(),
              decoration: InputDecoration(
                hintText: 'Type in ${voice.sourceLang.englishName}...',
                hintStyle: const TextStyle(color: PolyVoiceTheme.textMuted),
                border: InputBorder.none,
                isDense: true,
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: voice.turnState == ConversationTurnState.translating
                ? null
                : _submitTypedMessage,
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: Icon(
              engineReady ? Icons.send_rounded : Icons.download_rounded,
              size: 18,
            ),
          ),
        ],
      ),
    );
  }
}

class _HeaderIconPill extends StatelessWidget {
  const _HeaderIconPill({
    required this.icon,
    required this.onTap,
    this.label,
    this.active = false,
    this.accent,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String? label;
  final bool active;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final tint = active
        ? PolyVoiceTheme.tealGlow
        : (accent ?? PolyVoiceTheme.textPrimary);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: label != null ? 10 : 9,
          vertical: 8,
        ),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: active
              ? PolyVoiceTheme.tealGlow.withValues(alpha: 0.16)
              : Colors.white.withValues(alpha: 0.08),
          border: Border.all(
            color: active
                ? PolyVoiceTheme.tealGlow.withValues(alpha: 0.5)
                : Colors.white.withValues(alpha: 0.16),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: tint),
            if (label != null) ...[
              const SizedBox(width: 5),
              Text(
                label!,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: tint,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MessageGlassBubble extends StatelessWidget {
  const _MessageGlassBubble({
    required this.message,
    required this.onReplay,
    required this.onCopy,
  });

  final ConversationMessage message;
  final VoidCallback onReplay;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      padding: const EdgeInsets.all(14),
      borderRadius: 22,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                '${message.sourceLang.englishName} → ${message.targetLang.englishName}',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: PolyVoiceTheme.cyanAccent,
                ),
              ),
              const Spacer(),
              Icon(
                message.isVoiceOrigin
                    ? Icons.mic_none_rounded
                    : Icons.keyboard_alt_outlined,
                size: 14,
                color: PolyVoiceTheme.textMuted,
              ),
              const SizedBox(width: 4),
              Text(
                _formatTime(message.timestamp),
                style: const TextStyle(
                  fontSize: 11,
                  color: PolyVoiceTheme.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            message.sourceText,
            textDirection: message.sourceLang.textDirection,
            style: const TextStyle(
              fontSize: 14.5,
              color: PolyVoiceTheme.textSecondary,
              height: 1.35,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Divider(
              height: 1,
              color: Colors.white.withValues(alpha: 0.12),
            ),
          ),
          Text(
            message.translatedText,
            textDirection: message.targetLang.textDirection,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: PolyVoiceTheme.textPrimary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _BubbleActionButton(
                icon: message.ttsAvailable
                    ? Icons.volume_up_rounded
                    : Icons.volume_off_rounded,
                label: message.ttsAvailable ? 'Replay Voice' : 'No Voice Pack',
                onTap: message.ttsAvailable ? onReplay : null,
              ),
              const SizedBox(width: 8),
              _BubbleActionButton(
                icon: Icons.copy_rounded,
                label: 'Copy',
                onTap: onCopy,
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _formatTime(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }
}

class _BubbleActionButton extends StatelessWidget {
  const _BubbleActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: Colors.white.withValues(alpha: onTap != null ? 0.08 : 0.03),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.14),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: onTap != null
                  ? PolyVoiceTheme.tealGlow
                  : PolyVoiceTheme.textMuted,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: onTap != null
                    ? PolyVoiceTheme.textPrimary
                    : PolyVoiceTheme.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FaceToFaceHalf extends StatelessWidget {
  const _FaceToFaceHalf({
    required this.speakerLanguage,
    required this.listeningLanguage,
    required this.latestMessage,
    required this.isPartnerSide,
    required this.isBusy,
    required this.onSpeakTap,
    this.onReplay,
  });

  final AppLanguage speakerLanguage;
  final AppLanguage listeningLanguage;
  final ConversationMessage? latestMessage;
  final bool isPartnerSide;
  final bool isBusy;
  final VoidCallback onSpeakTap;
  final VoidCallback? onReplay;

  @override
  Widget build(BuildContext context) {
    String displayText = 'Tap Speak to talk in ${speakerLanguage.englishName}';
    AppLanguage displayLang = speakerLanguage;

    if (latestMessage != null) {
      if (latestMessage!.targetLang == speakerLanguage) {
        displayText = latestMessage!.translatedText;
        displayLang = latestMessage!.targetLang;
      } else if (latestMessage!.sourceLang == speakerLanguage) {
        displayText = latestMessage!.sourceText;
        displayLang = latestMessage!.sourceLang;
      } else {
        displayText = latestMessage!.translatedText;
        displayLang = latestMessage!.targetLang;
      }
    }

    return GlassCard(
      padding: const EdgeInsets.all(14),
      borderRadius: 22,
      tintColor: isPartnerSide
          ? PolyVoiceTheme.tealGlow.withValues(alpha: 0.08)
          : PolyVoiceTheme.cyanAccent.withValues(alpha: 0.08),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                '${speakerLanguage.englishName} (${speakerLanguage.nativeName})',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: PolyVoiceTheme.textSecondary,
                ),
              ),
              const Spacer(),
              if (onReplay != null)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: onReplay,
                  icon: const Icon(
                    Icons.volume_up_rounded,
                    size: 19,
                    color: PolyVoiceTheme.tealGlow,
                  ),
                ),
              FilledButton.icon(
                onPressed: isBusy ? null : onSpeakTap,
                icon: const Icon(Icons.mic_rounded, size: 16),
                label: const Text('Speak'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: SingleChildScrollView(
              child: Text(
                displayText,
                textDirection: displayLang.textDirection,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  height: 1.35,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
