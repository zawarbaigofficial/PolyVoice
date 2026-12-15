# ONNX Runtime Java / JNI bindings (required in release builds)
-keep class ai.onnxruntime.** { *; }
-dontwarn ai.onnxruntime.**

# Flutter ONNX Runtime plugin
-keep class com.github.nicklasl.flutter_onnxruntime.** { *; }
-keep class **OnnxRuntimePlugin** { *; }

# Speech-to-Text & TTS plugins
-keep class com.csdcorp.speech_to_text.** { *; }
-keep class com.tundralabs.fluttertts.** { *; }
-keep class com.baseflow.permissionhandler.** { *; }

# Offline voice recording and audio playback plugins
-keep class com.llfbandit.record.** { *; }
-keep class xyz.luan.audioplayers.** { *; }
