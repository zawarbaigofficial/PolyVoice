import 'package:material_ui/material_ui.dart';

import '../../models/translation_models.dart';
import '../../services/m2m100_onnx_service.dart';
import '../../services/model_download_service.dart';
import '../../services/voice_io_service.dart';
import '../glass_theme.dart';
import 'glass_card.dart';

class SetupSheet extends StatefulWidget {
  const SetupSheet({
    super.key,
    required this.downloadService,
    required this.onnxService,
    required this.voiceService,
    required this.onEnsureEngineLoaded,
  });

  final ModelDownloadService downloadService;
  final M2M100OnnxService onnxService;
  final VoiceIoService voiceService;
  final Future<void> Function() onEnsureEngineLoaded;

  @override
  State<SetupSheet> createState() => _SetupSheetState();
}

class _SetupSheetState extends State<SetupSheet> {
  late final TextEditingController _urlController;
  String? _urlError;
  String _modelDir = '';
  int _storageBytes = 0;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.downloadService.baseUrl);
    _loadStorageStats();
  }

  Future<void> _loadStorageStats() async {
    final paths = await widget.downloadService.getModelPaths();
    final bytes = await widget.downloadService.getDownloadedBytesTotal();
    if (!mounted) return;
    setState(() {
      _modelDir = paths.directory;
      _storageBytes = bytes;
    });
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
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
        final snap = widget.downloadService.snapshot;
        final isDownloading =
            snap.state == EngineReadinessState.downloading ||
                snap.state == EngineReadinessState.verifying;
        final isPaused = snap.state == EngineReadinessState.paused;
        final filesReady = snap.state == EngineReadinessState.ready;
        final engineReady = widget.onnxService.isReady;
        final engineLoading = widget.onnxService.isLoading;

        return DraggableScrollableSheet(
          initialChildSize: 0.78,
          minChildSize: 0.5,
          maxChildSize: 0.94,
          expand: false,
          builder: (context, scrollController) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
              child: GlassCard(
                borderRadius: 28,
                blurSigma: 26,
                tintColor: const Color(0xFF141F38).withValues(alpha: 0.78),
                child: ListView(
                  controller: scrollController,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Offline Language Setup',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Download the offline pack once to translate and use voice '
                      'input and spoken playback for English, Urdu, Uzbek, and '
                      'Russian without internet.',
                      style: TextStyle(
                        fontSize: 13.5,
                        color: PolyVoiceTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    _buildDownloadCard(
                      snap: snap,
                      isDownloading: isDownloading,
                      isPaused: isPaused,
                      filesReady: filesReady,
                      engineReady: engineReady,
                      engineLoading: engineLoading,
                    ),
                    const SizedBox(height: 16),
                    _buildVoiceSupportCard(),
                    const SizedBox(height: 16),
                    _buildAdvancedSection(filesReady, engineReady),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildDownloadCard({
    required DownloadProgressSnapshot snap,
    required bool isDownloading,
    required bool isPaused,
    required bool filesReady,
    required bool engineReady,
    required bool engineLoading,
  }) {
    final String statusHeadline;
    final Color statusColor;

    if (engineReady) {
      statusHeadline = 'Ready for offline translation';
      statusColor = PolyVoiceTheme.tealGlow;
    } else if (engineLoading) {
      statusHeadline = 'Warming up translation engine...';
      statusColor = PolyVoiceTheme.cyanAccent;
    } else if (snap.state == EngineReadinessState.verifying) {
      statusHeadline = 'Checking file integrity...';
      statusColor = PolyVoiceTheme.cyanAccent;
    } else if (isDownloading) {
      statusHeadline = snap.statusMessage ?? 'Downloading language pack...';
      statusColor = PolyVoiceTheme.cyanAccent;
    } else if (isPaused) {
      statusHeadline = 'Download paused';
      statusColor = PolyVoiceTheme.amberWarn;
    } else if (snap.state == EngineReadinessState.error) {
      statusHeadline = 'Download paused due to an error';
      statusColor = PolyVoiceTheme.coralAlert;
    } else if (filesReady) {
      statusHeadline = 'Language pack downloaded';
      statusColor = PolyVoiceTheme.tealGlow;
    } else {
      statusHeadline = 'Offline pack not downloaded yet';
      statusColor = PolyVoiceTheme.amberWarn;
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: Colors.white.withValues(alpha: 0.06),
        border: Border.all(color: statusColor.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                engineReady
                    ? Icons.verified_rounded
                    : isDownloading
                        ? Icons.downloading_rounded
                        : Icons.cloud_download_rounded,
                color: statusColor,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  statusHeadline,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          if (isDownloading || isPaused || snap.totalBytes > 0) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: isDownloading && snap.totalBytes == 0
                    ? null
                    : snap.fraction,
                minHeight: 8,
                backgroundColor: Colors.white.withValues(alpha: 0.1),
                valueColor: AlwaysStoppedAnimation<Color>(statusColor),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    snap.currentArtifactName.isEmpty
                        ? 'File ${snap.completedFiles} of ${snap.totalFiles}'
                        : '${snap.currentArtifactName} (${snap.completedFiles}/${snap.totalFiles})',
                    style: const TextStyle(
                      fontSize: 12,
                      color: PolyVoiceTheme.textSecondary,
                    ),
                  ),
                ),
                if (snap.totalBytes > 0)
                  Text(
                    '${_formatBytes(snap.receivedBytes)} / ${_formatBytes(snap.totalBytes)}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: PolyVoiceTheme.textSecondary,
                    ),
                  ),
              ],
            ),
          ],
          if (snap.errorMessage != null &&
              snap.state == EngineReadinessState.error) ...[
            const SizedBox(height: 10),
            Text(
              snap.errorMessage!,
              style: const TextStyle(
                fontSize: 12.5,
                color: PolyVoiceTheme.coralAlert,
              ),
            ),
          ],
          if (widget.onnxService.lastError != null && !engineReady) ...[
            const SizedBox(height: 10),
            Text(
              widget.onnxService.lastError!,
              style: const TextStyle(
                fontSize: 12.5,
                color: PolyVoiceTheme.coralAlert,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              if (!filesReady && !isDownloading)
                FilledButton.icon(
                  onPressed: () async {
                    final ok =
                        await widget.downloadService.startOrResumeDownload();
                    await _loadStorageStats();
                    if (ok) {
                      await widget.onEnsureEngineLoaded();
                      await widget.voiceService.refreshVoiceSupport();
                    }
                  },
                  icon: Icon(
                    isPaused ? Icons.play_arrow_rounded : Icons.download_rounded,
                  ),
                  label: Text(
                    isPaused
                        ? 'Resume Download'
                        : snap.state == EngineReadinessState.error
                            ? 'Retry Download'
                            : 'Download Offline Pack',
                  ),
                ),
              if (isDownloading)
                OutlinedButton.icon(
                  onPressed: () => widget.downloadService.pauseDownload(),
                  icon: const Icon(Icons.pause_rounded),
                  label: const Text('Pause'),
                ),
              if (filesReady && !engineReady && !engineLoading)
                FilledButton.icon(
                  onPressed: widget.onEnsureEngineLoaded,
                  icon: const Icon(Icons.bolt_rounded),
                  label: const Text('Load Translator'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildVoiceSupportCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: Colors.white.withValues(alpha: 0.05),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Voice Input & Spoken Playback',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () => widget.voiceService.refreshVoiceSupport(),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Recheck'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            widget.voiceService.offlineVoiceReady
                ? 'Offline voice is ready for all languages.'
                : 'Download the offline pack for voice input and spoken playback in all languages.',
            style: const TextStyle(
              fontSize: 12.5,
              color: PolyVoiceTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          for (final lang in AppLanguage.values)
            _VoiceSupportRow(
              language: lang,
              support: widget.voiceService.voiceSupport[lang],
            ),
          if (widget.voiceService.micPermissionDenied) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => widget.voiceService.openMicSettings(),
              icon: const Icon(Icons.settings_rounded),
              label: const Text('Enable Microphone Permission'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAdvancedSection(bool filesReady, bool engineReady) {
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          color: Colors.white.withValues(alpha: 0.04),
          border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
        ),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          title: const Text(
            'Model & Engine Status (Advanced)',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: PolyVoiceTheme.textSecondary,
            ),
          ),
          children: [
            const _DiagRow(
              label: 'Runtime',
              value: 'M2M100-418M INT8 ONNX (Isolate Worker)',
            ),
            _DiagRow(
              label: 'ONNX Sessions',
              value: engineReady ? 'Encoder & Decoder Loaded' : 'Unloaded',
            ),
            _DiagRow(
              label: 'Vocabulary Size',
              value: widget.onnxService.vocabSize > 0
                  ? '${widget.onnxService.vocabSize} tokens'
                  : 'Pending load',
            ),
            _DiagRow(
              label: 'Last Inference',
              value: widget.onnxService.lastInferenceMs != null
                  ? '${widget.onnxService.lastInferenceMs} ms (${widget.onnxService.lastTokenCount ?? 0} tokens)'
                  : '—',
            ),
            _DiagRow(
              label: 'Disk Usage',
              value: _formatBytes(_storageBytes),
            ),
            _DiagRow(
              label: 'Model Folder',
              value: _modelDir.isEmpty ? '—' : _modelDir,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _urlController,
              style: const TextStyle(fontSize: 12.5),
              decoration: InputDecoration(
                labelText: 'Model Repository Base URL',
                errorText: _urlError,
                isDense: true,
                filled: true,
                fillColor: Colors.white.withValues(alpha: 0.06),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                OutlinedButton(
                  onPressed: () async {
                    try {
                      await widget.downloadService
                          .setBaseUrl(_urlController.text);
                      if (mounted) {
                        setState(() => _urlError = null);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Updated model repository URL.'),
                          ),
                        );
                      }
                    } catch (e) {
                      setState(() => _urlError = e.toString());
                    }
                  },
                  child: const Text('Save URL'),
                ),
                const Spacer(),
                if (filesReady || _storageBytes > 0)
                  TextButton(
                    onPressed: () async {
                      await widget.onnxService.disposeEngine();
                      await widget.downloadService.deleteDownloadedModels();
                      await widget.voiceService.refreshVoiceSupport();
                      await _loadStorageStats();
                    },
                    style: TextButton.styleFrom(
                      foregroundColor: PolyVoiceTheme.coralAlert,
                    ),
                    child: const Text('Delete Local Models'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    final mb = bytes / (1024 * 1024);
    if (mb < 1024) {
      return '${mb.toStringAsFixed(1)} MB';
    }
    return '${(mb / 1024).toStringAsFixed(2)} GB';
  }
}

class _VoiceSupportRow extends StatelessWidget {
  const _VoiceSupportRow({
    required this.language,
    required this.support,
  });

  final AppLanguage language;
  final LanguageVoiceSupport? support;

  @override
  Widget build(BuildContext context) {
    final sttOk = support?.sttAvailable ?? false;
    final ttsOk = support?.ttsAvailable ?? false;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(
            width: 82,
            child: Text(
              language.englishName,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
            ),
          ),
          _MiniStatusTag(
            label: sttOk ? 'Mic OK' : 'Type only',
            ok: sttOk,
          ),
          const SizedBox(width: 8),
          _MiniStatusTag(
            label: ttsOk ? 'Speaker OK' : 'Text only',
            ok: ttsOk,
          ),
        ],
      ),
    );
  }
}

class _MiniStatusTag extends StatelessWidget {
  const _MiniStatusTag({
    required this.label,
    required this.ok,
  });

  final String label;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    final color = ok ? PolyVoiceTheme.tealGlow : PolyVoiceTheme.textMuted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: color.withValues(alpha: 0.14),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: ok ? PolyVoiceTheme.tealGlow : PolyVoiceTheme.textSecondary,
        ),
      ),
    );
  }
}

class _DiagRow extends StatelessWidget {
  const _DiagRow({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                color: PolyVoiceTheme.textMuted,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 12,
                color: PolyVoiceTheme.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
