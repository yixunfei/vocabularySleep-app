#define NOMINMAX
#include <windows.h>
#include <audioclient.h>
#include <audioclientactivationparams.h>
#include <mmdeviceapi.h>
#include <wrl.h>

#include <algorithm>
#include <chrono>
#include <cstdlib>
#include <iostream>

using Microsoft::WRL::ComPtr;

class ProcessAudioActivation final : public Microsoft::WRL::RuntimeClass<
    Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>,
    Microsoft::WRL::FtmBase, IActivateAudioInterfaceCompletionHandler> {
 public:
  ~ProcessAudioActivation() { if (ready_) CloseHandle(ready_); }

  HRESULT Begin(DWORD pid) {
    ready_ = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    if (!ready_) return HRESULT_FROM_WIN32(GetLastError());
    AUDIOCLIENT_ACTIVATION_PARAMS parameters{};
    parameters.ActivationType = AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK;
    parameters.ProcessLoopbackParams.TargetProcessId = pid;
    parameters.ProcessLoopbackParams.ProcessLoopbackMode =
        PROCESS_LOOPBACK_MODE_INCLUDE_TARGET_PROCESS_TREE;
    PROPVARIANT activation{};
    activation.vt = VT_BLOB;
    activation.blob = {sizeof(parameters), reinterpret_cast<BYTE*>(&parameters)};
    ComPtr<IActivateAudioInterfaceAsyncOperation> operation;
    HRESULT result = ActivateAudioInterfaceAsync(VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK,
        __uuidof(IAudioClient), &activation, this, &operation);
    if (FAILED(result)) return result;
    return WaitForSingleObject(ready_, 5000) == WAIT_OBJECT_0
        ? result_ : HRESULT_FROM_WIN32(ERROR_TIMEOUT);
  }

  STDMETHOD(ActivateCompleted)(IActivateAudioInterfaceAsyncOperation* operation) override {
    ComPtr<IUnknown> output;
    HRESULT activation = E_FAIL;
    result_ = operation->GetActivateResult(&activation, &output);
    if (SUCCEEDED(result_)) result_ = activation;
    if (SUCCEEDED(result_)) result_ = output.As(&client);
    SetEvent(ready_);
    return S_OK;
  }

  ComPtr<IAudioClient> client;

 private:
  HANDLE ready_ = nullptr;
  HRESULT result_ = E_PENDING;
};

HRESULT Drain(IAudioCaptureClient& capture, UINT32& frames, int& peak) {
  UINT32 available = 0;
  HRESULT result = capture.GetNextPacketSize(&available);
  while (SUCCEEDED(result) && available > 0) {
    BYTE* data = nullptr;
    UINT32 read = 0;
    DWORD flags = 0;
    result = capture.GetBuffer(&data, &read, &flags, nullptr, nullptr);
    if (FAILED(result)) return result;
    if ((flags & AUDCLNT_BUFFERFLAGS_SILENT) == 0) {
      const auto* values = reinterpret_cast<const short*>(data);
      for (UINT32 index = 0; index < read * 2; ++index) {
        peak = std::max(peak, std::abs(static_cast<int>(values[index])));
      }
    }
    frames += read;
    result = capture.ReleaseBuffer(read);
    if (FAILED(result)) return result;
    result = capture.GetNextPacketSize(&available);
  }
  return result;
}

HRESULT Observe(DWORD pid, const wchar_t* stopPath) {
  using namespace std::chrono;
  auto activation = Microsoft::WRL::Make<ProcessAudioActivation>();
  if (!activation) return E_OUTOFMEMORY;
  HRESULT result = activation->Begin(pid);
  if (FAILED(result)) return result;
  auto& client = activation->client;
  WAVEFORMATEX format{WAVE_FORMAT_PCM, 2, 44100, 176400, 4, 16, 0};
  result = client->Initialize(AUDCLNT_SHAREMODE_SHARED,
      AUDCLNT_STREAMFLAGS_LOOPBACK | AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM,
      0, 0, &format, nullptr);
  if (FAILED(result)) return result;
  ComPtr<IAudioCaptureClient> stream;
  result = client->GetService(IID_PPV_ARGS(&stream));
  if (FAILED(result)) return result;
  result = client->Start();
  if (FAILED(result)) return result;
  std::cerr << "WASAPI process loopback: PCM16 stereo 44100 Hz\n";
  const auto deadline = steady_clock::now() + seconds(45);
  do {
    UINT32 frames = 0;
    int peak = 0;
    result = Drain(*stream.Get(), frames, peak);
    if (FAILED(result)) break;
    const auto now = duration_cast<milliseconds>(system_clock::now().time_since_epoch()).count();
    std::cout << now << ',' << pid << ',' << frames << ',' << peak / 32768.0 << std::endl;
    Sleep(20);
  } while (steady_clock::now() < deadline && GetFileAttributesW(stopPath) == INVALID_FILE_ATTRIBUTES);
  const HRESULT stopped = client->Stop();
  return FAILED(result) ? result : stopped;
}

int wmain(int argc, wchar_t** argv) {
  if (argc != 3) return 2;
  wchar_t* end = nullptr;
  const DWORD pid = wcstoul(argv[1], &end, 10);
  if (pid == 0 || *end != 0) return 2;
  const HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return 1;
  wchar_t path[MAX_PATH]{};
  DWORD length = MAX_PATH;
  const BOOL identified = QueryFullProcessImageNameW(process, 0, path, &length);
  CloseHandle(process);
  if (!identified) return 1;
  std::wcerr << L"Process " << pid << L": " << path << L'\n';
  HRESULT result = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  if (FAILED(result)) return 1;
  result = Observe(pid, argv[2]);
  CoUninitialize();
  if (FAILED(result)) std::cerr << "Core Audio HRESULT 0x" << std::hex << result << '\n';
  return FAILED(result) ? 1 : 0;
}
