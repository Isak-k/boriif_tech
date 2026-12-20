# Boriif Tech app-level R8/ProGuard rules.
#
# Google Mobile Ads pulls in WorkManager 2.7.0 + Room 2.2.5, whose database
# implementation classes are looked up reflectively during process startup
# (androidx.startup.InitializationProvider). R8 release shrinking removes them
# otherwise, crashing the app before the Flutter UI initializes with:
#   "Failed to create an instance of androidx.work.impl.WorkDatabase"

# Preserve WorkManager Room database classes during R8 optimization
-keep class androidx.work.impl.WorkDatabase { *; }
-keep class androidx.work.impl.WorkDatabase_Impl { *; }
