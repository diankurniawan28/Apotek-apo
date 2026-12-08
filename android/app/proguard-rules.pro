# Flutter & Plugin Keep Rules for Apotek Pribadi
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Keep MainActivity & MethodChannel handlers
-keep class id.apotekpribadi.app.MainActivity { *; }

# Keep sqflite & mobile_scanner / ML Kit barcode scanning classes
-keep class com.tekartik.sqflite.** { *; }
-keep class dev.steenbakker.mobile_scanner.** { *; }
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_barcode.** { *; }
-dontwarn com.google.mlkit.**
-dontwarn com.google.android.gms.**

# Flutter deferred components hanya dipakai saat play feature delivery aktif;
# aplikasi ini tidak memakai Play Core split install, jadi cukup di-dontwarn.
-dontwarn com.google.android.play.core.**
