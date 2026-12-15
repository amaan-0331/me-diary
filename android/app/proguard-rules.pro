# WorkManager (Drive backup, the copy in Documents/Me) makes its Room database by reflection.
# Room 2.6's own rule keeps the class but not its constructor, so R8 removed it and Me crashed
# at startup ("NoSuchMethodException: WorkDatabase_Impl.<init>").
-keep class * extends androidx.room.RoomDatabase { <init>(); }

# LiteRT (Ai.kt) calls into its Java classes from native code.
-keep class org.tensorflow.lite.** { *; }
-keep class com.google.ai.edge.litert.** { *; }

# LiteRT-LM (Talk.kt) does the same: its native library reads SamplerConfig, ThinkingConfig and
# the rest by name. Without this, starting a talk crashed in release builds only
# ("NoSuchMethodError: SamplerConfig.getTopK").
-keep class com.google.ai.edge.litertlm.** { *; }

# Crash reports (Sentry) name the app's own classes and lines, so they read without a mapping
# file: keep the names and line numbers of dev.amaan.diary (a few KB).
-keepattributes SourceFile,LineNumberTable
-keepnames class dev.amaan.diary.** { *; }
