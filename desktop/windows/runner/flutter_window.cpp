#include "flutter_window.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {
using flutter::EncodableMap;
using flutter::EncodableValue;

const EncodableValue* FindArgument(const EncodableMap* args, const char* key) {
  if (!args) return nullptr;
  const auto it = args->find(EncodableValue(key));
  return it == args->end() ? nullptr : &it->second;
}

std::optional<COLORREF> ReadColor(const EncodableValue* value) {
  // Every 24-bit RGB value uses the standard codec's int32 representation.
  const auto* rgb = std::get_if<int32_t>(value);
  if (!rgb || *rgb < 0 || *rgb > 0xFFFFFF) return std::nullopt;
  return RGB(*rgb >> 16, (*rgb >> 8) & 0xFF, *rgb & 0xFF);
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {
  const auto& args = project_.dart_entrypoint_arguments();
  start_hidden_ = std::find(args.begin(), args.end(), "--hidden") != args.end();
}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  flutter::MethodChannel<EncodableValue> theme_channel(
      flutter_controller_->engine()->messenger(), "agent_sync/window_theme",
      &flutter::StandardMethodCodec::GetInstance());
  theme_channel.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "apply") {
      result->NotImplemented();
      return;
    }
    const auto* args = std::get_if<EncodableMap>(call.arguments());
    const auto* dark = std::get_if<bool>(FindArgument(args, "dark"));
    const auto background = ReadColor(FindArgument(args, "background"));
    const auto foreground = ReadColor(FindArgument(args, "foreground"));
    if (!dark || !background || !foreground) {
      result->Error("invalid_arguments", "Expected dark and two 24-bit RGB colors.");
      return;
    }
    SetCaptionTheme(*dark, *background, *foreground);
    result->Success();
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    if (!start_hidden_) {
      this->Show();
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
