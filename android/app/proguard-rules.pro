# Google's code scanner finds its parts by name and makes them with their empty constructor. The rule
# that comes with it keeps only the classes, and the build then removes the constructors: without this,
# the scanner fails in every release build.
-keep class * implements com.google.firebase.components.ComponentRegistrar { void <init>(); }
