#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/event_channel.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "audio_capture.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Real-time spectrum of what is playing ("skeq/spectrum" event channel).
  // Capture runs only while Dart listens.
  void SetUpSpectrumChannel();
  AudioCapture audio_capture_;
  std::unique_ptr<flutter::EventChannel<flutter::EncodableValue>> spectrum_channel_;
  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> spectrum_sink_;

  // Media buttons ("skeq/media"): sends the keyboard media keys, so they
  // control whichever app is playing (Spotify, browser, VLC, …).
  void SetUpMediaChannel();
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> media_channel_;

  // App helpers ("skeq/app"): runAsAdmin starts a program elevated in a
  // given working folder (Equalizer APO's Device Selector needs its own
  // folder to find its Qt plugins).
  void SetUpAppChannel();
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> app_channel_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
