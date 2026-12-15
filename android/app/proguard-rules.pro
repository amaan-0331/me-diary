# WorkManager (Drive backup, the copy in Documents/Me) makes its Room database by reflection.
# Room 2.6's own rule keeps the class but not its constructor, so R8 removed it and Me crashed
# at startup ("NoSuchMethodException: WorkDatabase_Impl.<init>").
-keep class * extends androidx.room.RoomDatabase { <init>(); }

# LiteRT (Ai.kt) calls into its Java classes from native code.
-keep class org.tensorflow.lite.** { *; }
-keep class com.google.ai.edge.litert.** { *; }
