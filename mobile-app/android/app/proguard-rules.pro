# Keep CameraX & Camera2 provider classes in R8 Release builds
-keep class androidx.camera.** { *; }
-keep interface androidx.camera.** { *; }
-keep class androidx.camera.camera2.Camera2Config$DefaultProvider { *; }
-keep class * implements androidx.camera.core.CameraXConfig$Provider { *; }

# Keep ML Kit Barcode Scanning & mobile_scanner plugin classes
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.libraries.barhopper.** { *; }
-keep class dev.steenbakker.mobile_scanner.** { *; }

