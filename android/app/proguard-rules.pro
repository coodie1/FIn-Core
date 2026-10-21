# Flutter ProGuard / R8 Rules for UdharBook Release Builds

# Core Flutter engine and plugin bindings
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.**  { *; }
-keep class io.flutter.util.**  { *; }
-keep class io.flutter.view.**  { *; }
-keep class io.flutter.**  { *; }
-keep class io.flutter.plugins.**  { *; }

# Keep native JNI methods
-keepclasseswithmembernames class * {
    native <methods>;
}

# Preserve Hive serialization and type adapters
-keepattributes *Annotation*
-keepclassmembers class * {
    @com.google.gson.annotations.SerializedName <fields>;
}

# Android KeyStore and Jetpack Security for encrypted storage
-keep class androidx.security.crypto.** { *; }
-dontwarn androidx.security.crypto.**

# Suppress harmless missing-class warnings from transitive plugins
-dontwarn io.flutter.embedding.**
-dontwarn com.google.android.gms.**
-dontwarn com.google.errorprone.annotations.**
