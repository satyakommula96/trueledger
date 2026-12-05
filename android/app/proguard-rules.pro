# App-specific R8/ProGuard rules for release builds.
#
# This file is referenced by android/app/build.gradle.kts. AGP 8 silently
# ignored it being missing; AGP 9 fails the build, so it must exist.
# Flutter and its plugins ship their own consumer rules, so nothing is
# needed here yet. Add -keep rules if release builds strip classes used via
# reflection.
