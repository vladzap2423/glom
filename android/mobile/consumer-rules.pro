# GoBridgeTransport locates the generated gomobile API by reflection.
-keep class io.glom.bridge.Bridge { public *; }
-keep class io.glom.bridge.Client { public *; }
-keep class go.** { *; }
-keep class io.glom.bridge.** { *; }
-keepclasseswithmembernames class * { native <methods>; }
