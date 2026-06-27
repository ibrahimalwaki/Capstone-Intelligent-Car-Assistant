@echo off
echo Generating Flutter ephemeral files...
flutter pub get
flutter build windows --debug
echo Done! You can now build with CMake.

