#ifndef RUNNER_YOUTUBE_PLUGIN_H_
#define RUNNER_YOUTUBE_PLUGIN_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>

// Le navigateur intégré (onglet YouTube) n'est chargé qu'à la première
// ouverture de l'onglet : `RegisterPlugins` garde seulement sa place (voir
// runner/CMakeLists.txt), et ce canal le démarre quand l'onglet le demande.
std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
CreateYoutubeChannel(flutter::BinaryMessenger* messenger);

#endif  // RUNNER_YOUTUBE_PLUGIN_H_
