#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
// After windows.h, which defines the types it uses.
#include <tlhelp32.h>

#include <string>
#include <wchar.h>

#include "flutter_window.h"
#include "utils.h"

// Full path of a process executable (empty if not accessible).
static std::wstring ProcessPath(HANDLE process) {
  wchar_t path[MAX_PATH * 2];
  DWORD size = static_cast<DWORD>(std::size(path));
  if (!::QueryFullProcessImageNameW(process, 0, path, &size)) return L"";
  return std::wstring(path, size);
}

// Only one Choupiflix at a time: two copies would fight over the room and the
// files, and lock the update. If a window is already open, bring it to the
// front and stop. Otherwise the other copy is stuck without a window: close it
// and start normally.
static bool HandleOtherInstance() {
  ::CreateMutexW(nullptr, FALSE, L"Local\\ChoupiflixSingleInstance");
  if (::GetLastError() != ERROR_ALREADY_EXISTS) return true;

  for (int i = 0; i < 50; i++) {
    HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"Choupiflix");
    if (existing != nullptr && ::IsWindowVisible(existing)) {
      if (::IsIconic(existing)) ::ShowWindow(existing, SW_RESTORE);
      ::SetForegroundWindow(existing);
      return false;
    }
    if (existing == nullptr) break;
    ::Sleep(100);  // Window not shown yet (still starting).
  }

  HANDLE self = ::GetCurrentProcess();
  const std::wstring my_path = ProcessPath(self);
  const DWORD my_pid = ::GetCurrentProcessId();
  HANDLE snapshot = ::CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot == INVALID_HANDLE_VALUE) return true;
  PROCESSENTRY32W entry{};
  entry.dwSize = sizeof(entry);
  for (BOOL ok = ::Process32FirstW(snapshot, &entry); ok; ok = ::Process32NextW(snapshot, &entry)) {
    if (entry.th32ProcessID == my_pid) continue;
    HANDLE other = ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_TERMINATE | SYNCHRONIZE, FALSE,
                                 entry.th32ProcessID);
    if (other == nullptr) continue;
    if (!my_path.empty() && _wcsicmp(ProcessPath(other).c_str(), my_path.c_str()) == 0) {
      ::TerminateProcess(other, 0);
      ::WaitForSingleObject(other, 3000);
    }
    ::CloseHandle(other);
  }
  ::CloseHandle(snapshot);
  return true;
}

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  // Update mode: the new version, started from the temporary folder, installs
  // itself while the old one exits. No window is shown (the Dart side never
  // starts the interface), and the single-instance check must not stop it.
  const bool installing =
      command_line != nullptr && ::wcsstr(command_line, L"--choupiflix-install") != nullptr;
  if (!installing && !HandleOtherInstance()) return EXIT_SUCCESS;

  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 800);
  if (!window.Create(L"Choupiflix", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  // Exit right away: otherwise a video player thread can keep the process
  // alive without a window (and lock the next update).
  ::TerminateProcess(::GetCurrentProcess(), EXIT_SUCCESS);
  return EXIT_SUCCESS;
}
