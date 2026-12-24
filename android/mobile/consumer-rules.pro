# GoBridgeTransport locates the generated gomobile API by reflection.
-keep class io.pingvela.bridge.Bridge { public *; }
-keep class io.pingvela.bridge.Client { public *; }
-keep class go.** { *; }
-keep class io.pingvela.bridge.** { *; }
-keepclasseswithmembernames class * { native <methods>; }
