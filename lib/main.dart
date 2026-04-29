import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

void main() {
  runApp(const MindShellApp());
}

class MindShellApp extends StatelessWidget {
  const MindShellApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MindShell',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.cyanAccent,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const MindShellHomePage(),
    );
  }
}

enum AppStatus {
  idle,
  recording,
  transcribing,
  thinking,
}

enum CaptureSource {
  microphone,
  computerAudio,
  both,
}

class MindShellHomePage extends StatefulWidget {
  const MindShellHomePage({super.key});

  @override
  State<MindShellHomePage> createState() => _MindShellHomePageState();
}

class _MindShellHomePageState extends State<MindShellHomePage> {
  final AudioRecorder _recorder = AudioRecorder();

  static const String openAiApiKey ="";

  AppStatus _status = AppStatus.idle;
  CaptureSource _captureSource = CaptureSource.microphone;

  List<InputDevice> _inputDevices = [];

  InputDevice? _selectedMicrophoneDevice;
  InputDevice? _selectedComputerAudioDevice;
  InputDevice? _selectedMixedDevice;

  String _transcript = '';
  String _gptAnswer = '';
  String _message = 'Ready';

  @override
  void initState() {
    super.initState();
    _loadInputDevices();
  }

  @override
  void dispose() {
    _recorder.dispose();
    super.dispose();
  }

  bool get _isRecording => _status == AppStatus.recording;

  bool get _isBusy =>
      _status == AppStatus.recording ||
      _status == AppStatus.transcribing ||
      _status == AppStatus.thinking;

  String get _statusText {
    switch (_status) {
      case AppStatus.idle:
        return 'Ready';
      case AppStatus.recording:
        return 'Recording...';
      case AppStatus.transcribing:
        return 'Transcribing audio...';
      case AppStatus.thinking:
        return 'GPT is thinking...';
    }
  }

  String get _sourceName {
    switch (_captureSource) {
      case CaptureSource.microphone:
        return 'Microphone';
      case CaptureSource.computerAudio:
        return 'Computer audio';
      case CaptureSource.both:
        return 'Both';
    }
  }

  Future<void> _loadInputDevices() async {
    try {
      final devices = await _recorder.listInputDevices();

      setState(() {
        _inputDevices = devices;

        if (devices.isNotEmpty) {
          _selectedMicrophoneDevice ??= _guessDevice(
            devices,
            keywords: ['microphone', 'mic', 'array', '麦克风'],
          );

          _selectedComputerAudioDevice ??= _guessDevice(
            devices,
            keywords: [
              'cable output',
              'vb-audio',
              'stereo mix',
              'what u hear',
              '立体声混音',
            ],
          );

          _selectedMixedDevice ??= _guessDevice(
            devices,
            keywords: [
              'cable output',
              'vb-audio',
              'stereo mix',
              'what u hear',
              '立体声混音',
            ],
          );

          _selectedMicrophoneDevice ??= devices.first;
          _selectedComputerAudioDevice ??= devices.first;
          _selectedMixedDevice ??= devices.first;
        }

        _message = 'Loaded ${devices.length} input device(s).';
      });
    } catch (e) {
      setState(() {
        _message = 'Failed to load input devices: $e';
      });
    }
  }

  InputDevice? _guessDevice(
    List<InputDevice> devices, {
    required List<String> keywords,
  }) {
    for (final device in devices) {
      final label = device.label.toLowerCase();
      final id = device.id.toLowerCase();

      for (final keyword in keywords) {
        if (label.contains(keyword.toLowerCase()) ||
            id.contains(keyword.toLowerCase())) {
          return device;
        }
      }
    }

    return null;
  }

  InputDevice? _currentSelectedDevice() {
    switch (_captureSource) {
      case CaptureSource.microphone:
        return _selectedMicrophoneDevice;
      case CaptureSource.computerAudio:
        return _selectedComputerAudioDevice;
      case CaptureSource.both:
        return _selectedMixedDevice;
    }
  }

  Future<void> _startRecording() async {
    if (openAiApiKey.isEmpty) {
      setState(() {
        _message = 'OpenAI API key is missing.';
        _gptAnswer =
            'Run the app like this:\n\n'
            'flutter run -d windows --dart-define=OPENAI_API_KEY=your_key_here';
      });
      return;
    }

    final selectedDevice = _currentSelectedDevice();

    if (selectedDevice == null) {
      setState(() {
        _message = 'Please select an input device first.';
      });
      return;
    }

    final hasPermission = await _recorder.hasPermission();

    if (!hasPermission) {
      setState(() {
        _message = 'Microphone/input permission denied.';
      });
      return;
    }

    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/mindshell_recording.wav';

    try {
      await _recorder.start(
        RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: 16000,
          numChannels: 1,
          device: selectedDevice,
        ),
        path: path,
      );

      setState(() {
        _status = AppStatus.recording;
        _transcript = '';
        _gptAnswer = '';
        _message =
            'Recording $_sourceName from: ${_deviceName(selectedDevice)}';
      });
    } catch (e) {
      setState(() {
        _status = AppStatus.idle;
        _message = 'Failed to start recording: $e';
      });
    }
  }

  Future<void> _stopAndAskGpt() async {
    try {
      final path = await _recorder.stop();

      if (path == null) {
        setState(() {
          _status = AppStatus.idle;
          _message = 'No audio file was recorded.';
        });
        return;
      }

      setState(() {
        _status = AppStatus.transcribing;
        _message = 'Audio recorded. Transcribing...';
      });

      final transcript = await _transcribeAudio(File(path));

      setState(() {
        _transcript = transcript;
        _status = AppStatus.thinking;
        _message = 'Transcript received. Asking GPT...';
      });

      final answer = await _askGpt(transcript);

      setState(() {
        _gptAnswer = answer;
        _status = AppStatus.idle;
        _message = 'Done.';
      });
    } catch (e) {
      setState(() {
        _status = AppStatus.idle;
        _message = 'Error: $e';
        _gptAnswer = 'Error: $e';
      });
    }
  }

  Future<String> _transcribeAudio(File audioFile) async {
    final request = http.MultipartRequest(
      'POST',
      Uri.parse('https://api.openai.com/v1/audio/transcriptions'),
    );

    request.headers['Authorization'] = 'Bearer $openAiApiKey';
    request.fields['model'] = 'gpt-4o-mini-transcribe';

    request.files.add(
      await http.MultipartFile.fromPath(
        'file',
        audioFile.path,
      ),
    );

    final response = await request.send();
    final body = await response.stream.bytesToString();

    if (response.statusCode != 200) {
      throw Exception(body);
    }

    final data = jsonDecode(body);
    return data['text'] ?? '';
  }

  Future<String> _askGpt(String transcript) async {
    if (transcript.trim().isEmpty) {
      return 'I could not detect speech. Try recording again with a louder audio source.';
    }

    final response = await http.post(
      Uri.parse('https://api.openai.com/v1/responses'),
      headers: {
        'Authorization': 'Bearer $openAiApiKey',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'model': 'gpt-4.1-mini',
        'input': '''
You are MindShell, a meeting and interview helper.

The user heard this:

$transcript

If this is an interview question, give a clear, confident, structured interview answer.
If this is meeting content, summarize the key point and suggest a useful response.
Keep the answer practical and concise.
''',
      }),
    );

    if (response.statusCode != 200) {
      throw Exception(response.body);
    }

    final data = jsonDecode(response.body);

    return data['output']?[0]?['content']?[0]?['text'] ??
        'No answer returned.';
  }

  String _deviceName(InputDevice device) {
    if (device.label.trim().isNotEmpty) {
      return device.label;
    }

    return device.id;
  }

  void _changeSource(CaptureSource source) {
    if (_isBusy) return;

    setState(() {
      _captureSource = source;

      if (source == CaptureSource.microphone) {
        _message = 'Microphone mode selected.';
      } else if (source == CaptureSource.computerAudio) {
        _message =
            'Computer audio mode selected. Choose CABLE Output, Stereo Mix, or another virtual input.';
      } else {
        _message =
            'Both mode selected. Choose a mixed input device, such as VB-CABLE Output or Stereo Mix.';
      }
    });
  }

  Widget _buildApiKeyStatus() {
    final hasKey = openAiApiKey.isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: hasKey
            ? Colors.greenAccent.withOpacity(0.08)
            : Colors.orangeAccent.withOpacity(0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: hasKey
              ? Colors.greenAccent.withOpacity(0.45)
              : Colors.orangeAccent.withOpacity(0.45),
        ),
      ),
      child: Row(
        children: [
          Icon(
            hasKey ? Icons.check_circle : Icons.warning_amber_rounded,
            color: hasKey ? Colors.greenAccent : Colors.orangeAccent,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              hasKey
                  ? 'OpenAI API key loaded from --dart-define.'
                  : 'OpenAI API key missing. Do not hardcode it in main.dart.',
              style: const TextStyle(color: Colors.white70),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSourceSelector() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF101820),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.cyanAccent.withOpacity(0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Capture Source',
            style: TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              ChoiceChip(
                label: const Text('Microphone'),
                selected: _captureSource == CaptureSource.microphone,
                onSelected: (_) => _changeSource(CaptureSource.microphone),
              ),
              ChoiceChip(
                label: const Text('Computer audio'),
                selected: _captureSource == CaptureSource.computerAudio,
                onSelected: (_) => _changeSource(CaptureSource.computerAudio),
              ),
              ChoiceChip(
                label: const Text('Both'),
                selected: _captureSource == CaptureSource.both,
                onSelected: (_) => _changeSource(CaptureSource.both),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (_captureSource == CaptureSource.microphone)
            _buildDeviceDropdown(
              title: 'Microphone input device',
              value: _selectedMicrophoneDevice,
              onChanged: (device) {
                setState(() {
                  _selectedMicrophoneDevice = device;
                });
              },
            ),
          if (_captureSource == CaptureSource.computerAudio)
            _buildDeviceDropdown(
              title: 'Computer audio input device',
              value: _selectedComputerAudioDevice,
              onChanged: (device) {
                setState(() {
                  _selectedComputerAudioDevice = device;
                });
              },
            ),
          if (_captureSource == CaptureSource.both)
            _buildDeviceDropdown(
              title: 'Mixed input device',
              value: _selectedMixedDevice,
              onChanged: (device) {
                setState(() {
                  _selectedMixedDevice = device;
                });
              },
            ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _isBusy ? null : _loadInputDevices,
            icon: const Icon(Icons.refresh),
            label: const Text('Refresh input devices'),
          ),
        ],
      ),
    );
  }

  Widget _buildDeviceDropdown({
    required String title,
    required InputDevice? value,
    required ValueChanged<InputDevice?> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 14,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: const Color(0xFF05080C),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white24),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<InputDevice>(
              value: value,
              isExpanded: true,
              hint: const Text('Select input device'),
              items: _inputDevices.map((device) {
                return DropdownMenuItem<InputDevice>(
                  value: device,
                  child: Text(
                    _deviceName(device),
                    overflow: TextOverflow.ellipsis,
                  ),
                );
              }).toList(),
              onChanged: _isBusy ? null : onChanged,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHelpBox() {
    String text;

    switch (_captureSource) {
      case CaptureSource.microphone:
        text =
            'Use this for your own voice. Select your laptop microphone, headset microphone, or external microphone.';
        break;
      case CaptureSource.computerAudio:
        text =
            'Use this for YouTube, Zoom, Teams, or interview audio. In Windows Volume Mixer, send Chrome/Zoom output to CABLE Input, then select CABLE Output here.';
        break;
      case CaptureSource.both:
        text =
            'The record package records one input device. For both, use a mixed device such as Stereo Mix or VB-CABLE Output, where microphone + computer audio are already mixed.';
        break;
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF0B1220),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.blueGrey),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white70,
          height: 1.45,
        ),
      ),
    );
  }

  Widget _buildControls() {
    return Row(
      children: [
        Expanded(
          child: FilledButton.icon(
            onPressed: _status == AppStatus.idle ? _startRecording : null,
            icon: const Icon(Icons.mic),
            label: const Text('Start'),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 16),
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: _isRecording ? _stopAndAskGpt : null,
            icon: const Icon(Icons.stop),
            label: const Text('Stop & Ask GPT'),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 16),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStatusCard() {
    final selectedDevice = _currentSelectedDevice();

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF101820),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: _isRecording
              ? Colors.cyanAccent.withOpacity(0.5)
              : Colors.white12,
        ),
      ),
      child: Row(
        children: [
          Icon(
            _isRecording ? Icons.graphic_eq : Icons.info_outline,
            color: _isRecording ? Colors.cyanAccent : Colors.white54,
            size: 34,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _statusText,
                  style: TextStyle(
                    color: _isRecording ? Colors.cyanAccent : Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  selectedDevice == null
                      ? 'No input device selected.'
                      : 'Selected: ${_deviceName(selectedDevice)}',
                  style: const TextStyle(
                    color: Colors.white70,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _message,
                  style: const TextStyle(
                    color: Colors.white54,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTextBox({
    required String title,
    required IconData icon,
    required String emptyText,
    required String text,
    double height = 170,
  }) {
    return Container(
      height: height,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF101820),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: Colors.cyanAccent),
          const SizedBox(width: 14),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    text.trim().isEmpty ? emptyText : text,
                    style: const TextStyle(
                      color: Colors.white70,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDeviceTips() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.orangeAccent.withOpacity(0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.orangeAccent.withOpacity(0.35)),
      ),
      child: const Text(
        'For computer audio:\n'
        '1. Windows Volume Mixer → set Chrome/YouTube output to CABLE Input.\n'
        '2. In MindShell → choose Computer audio → select CABLE Output.\n'
        '3. Press Start, play the video, then press Stop & Ask GPT.\n\n'
        'If you select Microphone Array or AMD Audio Device, it may record microphone input, not YouTube sound.',
        style: TextStyle(
          color: Colors.white70,
          height: 1.45,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF070B10),
      appBar: AppBar(
        title: const Text('MindShell'),
        backgroundColor: const Color(0xFF0B1118),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildApiKeyStatus(),
                  const SizedBox(height: 18),
                  _buildSourceSelector(),
                  const SizedBox(height: 14),
                  _buildHelpBox(),
                  const SizedBox(height: 18),
                  _buildControls(),
                  const SizedBox(height: 18),
                  _buildStatusCard(),
                  const SizedBox(height: 18),
                  _buildTextBox(
                    title: 'Transcript',
                    icon: Icons.text_fields,
                    emptyText: 'Voice text will appear here.',
                    text: _transcript,
                    height: 170,
                  ),
                  const SizedBox(height: 18),
                  _buildTextBox(
                    title: 'GPT Answer',
                    icon: Icons.smart_toy_outlined,
                    emptyText: 'GPT answer will appear here.',
                    text: _gptAnswer,
                    height: 260,
                  ),
                  const SizedBox(height: 18),
                  _buildDeviceTips(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}