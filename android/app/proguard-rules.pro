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

# flutter_secure_storage & Google Tink cryptographic primitives
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-keep class com.google.crypto.tink.** { *; }
-keep class com.google.crypto.tink.shaded.protobuf.** { *; }
-keepclassmembers class * extends com.google.crypto.tink.shaded.protobuf.GeneratedMessageLite { *; }
-dontwarn com.google.crypto.tink.**
-dontwarn javax.crypto.**

# Firebase Core, Firebase Auth & Google Play Services
-keep class com.google.firebase.** { *; }
-keep class com.google.firebase.auth.** { *; }
-keep class com.google.android.gms.** { *; }
-keepattributes Signature,InnerClasses,EnclosingMethod
-keep @androidx.annotation.Keep class * { *; }
-keepclassmembers class * {
    @androidx.annotation.Keep <fields>;
    @androidx.annotation.Keep <methods>;
}

# Flutter platform channels
-keep class io.flutter.plugin.common.** { *; }

# Suppress harmless missing-class warnings from transitive plugins
-dontwarn io.flutter.embedding.**
-dontwarn com.google.android.gms.**
-dontwarn com.google.errorprone.annotations.**
