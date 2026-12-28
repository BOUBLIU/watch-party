#include "youtube_plugin.h"

#include <windows.h>

#include <flutter/standard_method_codec.h>
#include <flutter_inappwebview_windows/flutter_inappwebview_windows_plugin_c_api.h>

namespace {

FlutterDesktopPluginRegistrarRef saved_registrar = nullptr;
bool started = false;

// Vrai si le plugin est démarré (une seule fois par lancement de l'app).
bool StartPlugin() {
  if (started) return true;
  if (!saved_registrar) return false;
  // Vérifié d'abord : appeler une DLL absente fermerait l'app.
  if (!::LoadLibraryW(L"flutter_inappwebview_windows_plugin.dll")) return false;
  FlutterInappwebviewWindowsPluginCApiRegisterWithRegistrar(saved_registrar);
  started = true;
  return true;
}

}  // namespace

// Appelée par generated_plugin_registrant.cc à la place de l'enregistrement du plugin.
extern "C" void ChoupiflixKeepYoutubeRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  saved_registrar = registrar;
}

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
CreateYoutubeChannel(flutter::BinaryMessenger* messenger) {
  auto channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "choupiflix/youtube",
          &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        if (call.method_name() != "start") {
          result->NotImplemented();
        } else if (StartPlugin()) {
          result->Success();
        } else {
          result->Error("plugin", "Navigateur intégré introuvable");
        }
      });
  return channel;
}
