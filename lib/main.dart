import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart' show DateFormat;

const String kDatabaseUrl =
    'https://esp32-health-patch-default-rtdb.asia-southeast1.firebasedatabase.app';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: const FirebaseOptions(
      apiKey: const String.fromEnvironment('FIREBASE_API_KEY'),
      appId: '1:340361999700:android:5a8f5608669437671404c1',
      messagingSenderId: '340361999700',
      projectId: 'esp32-health-patch',
      databaseURL: kDatabaseUrl,
    ),
  );
  runApp(const HealthPatchApp());
}

// ===================== HTTPS REST HELPER FOR RTDB =====================
Future<dynamic> rtdbGet(String path) async {
  final token = await FirebaseAuth.instance.currentUser?.getIdToken();
  if (token == null) throw Exception('Not signed in');
  final uri = Uri.parse('$kDatabaseUrl/$path.json?auth=$token');
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  try {
    final req = await client.getUrl(uri).timeout(const Duration(seconds: 6));
    final resp = await req.close().timeout(const Duration(seconds: 6));
    final body = await resp.transform(utf8.decoder).join();
    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      return jsonDecode(body);
    }
    throw Exception('HTTP ${resp.statusCode}: $body');
  } finally {
    client.close();
  }
}

Future<void> rtdbPut(String path, dynamic value) async {
  final token = await FirebaseAuth.instance.currentUser?.getIdToken();
  if (token == null) throw Exception('Not signed in');
  final uri = Uri.parse('$kDatabaseUrl/$path.json?auth=$token');
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  try {
    final req = await client.putUrl(uri).timeout(const Duration(seconds: 6));
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode(value));
    final resp = await req.close().timeout(const Duration(seconds: 6));
    final body = await resp.transform(utf8.decoder).join();
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw Exception('HTTP ${resp.statusCode}: $body');
    }
  } finally {
    client.close();
  }
}

class HealthPatchApp extends StatelessWidget {
  const HealthPatchApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ESP32 Health Patch (Prototype)',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: Colors.teal,
        useMaterial3: true,
      ),
      home: StreamBuilder<User?>(
        stream: FirebaseAuth.instance.authStateChanges(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Scaffold(body: Center(child: CircularProgressIndicator()));
          }
          if (snapshot.hasData) {
            return const DeviceGateScreen();
          }
          return const LoginScreen();
        },
      ),
    );
  }
}

// ===================== 1. LOGIN SCREEN =====================
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isRegister = false;
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final email = _emailController.text.trim();
      final password = _passwordController.text;
      if (_isRegister) {
        await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: email,
          password: password,
        );
      } else {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: email,
          password: password,
        );
      }
    } on FirebaseAuthException catch (e) {
      setState(() => _error = e.message ?? 'Authentication failed');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Health Patch Sign In')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text(
              'Prototype / Non-Diagnostic Monitor',
              style: TextStyle(fontWeight: FontWeight.w600, color: Colors.teal),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _emailController,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Email', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _passwordController,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Password', border: OutlineInputBorder()),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: Colors.red)),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _loading ? null : _submit,
                child: _loading
                    ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(_isRegister ? 'Create Account' : 'Sign In'),
              ),
            ),
            TextButton(
              onPressed: () => setState(() => _isRegister = !_isRegister),
              child: Text(_isRegister ? 'Already have an account? Sign In' : 'Need an account? Register'),
            ),
          ],
        ),
      ),
    );
  }
}

// ===================== 2. DEVICE PAIRING GATE =====================
class DeviceGateScreen extends StatefulWidget {
  const DeviceGateScreen({super.key});

  @override
  State<DeviceGateScreen> createState() => _DeviceGateScreenState();
}

class _DeviceGateScreenState extends State<DeviceGateScreen> {
  String? _pairedDeviceId;
  bool _checking = true;

  @override
  void initState() {
    super.initState();
    _loadPairedDevice();
  }

  Future<void> _loadPairedDevice() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      if (mounted) setState(() => _checking = false);
      return;
    }
    String? found;
    try {
      final data = await rtdbGet('users/$uid/devices');
      if (data is Map) {
        for (final entry in data.entries) {
          if (entry.value == true) {
            found = entry.key.toString();
            break;
          }
        }
      }
    } catch (_) {
      // Fall through to pairing screen
    } finally {
      if (mounted) {
        setState(() {
          _pairedDeviceId = found;
          _checking = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_pairedDeviceId == null) {
      return DevicePairingScreen(
        onPaired: (deviceId) => setState(() => _pairedDeviceId = deviceId),
      );
    }
    return DashboardShell(
      deviceId: _pairedDeviceId!,
      onUnpair: () => setState(() => _pairedDeviceId = null),
    );
  }
}

class DevicePairingScreen extends StatefulWidget {
  final ValueChanged<String> onPaired;
  const DevicePairingScreen({super.key, required this.onPaired});

  @override
  State<DevicePairingScreen> createState() => _DevicePairingScreenState();
}

class _DevicePairingScreenState extends State<DevicePairingScreen> {
  final _deviceIdController = TextEditingController(text: 'esp32_patch_001');
  bool _saving = false;
  String? _error;

  Future<void> _pairDevice() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final deviceId = _deviceIdController.text.trim();
    if (uid == null || deviceId.isEmpty) return;

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await rtdbPut('devices/$deviceId/ownerUid', uid);
      await rtdbPut('users/$uid/devices/$deviceId', true);
      widget.onPaired(deviceId);
    } catch (e) {
      setState(() => _error = 'Could not pair: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Pair Health Patch'),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout),
            onPressed: () => FirebaseAuth.instance.signOut(),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Enter your ESP32 prototype Device ID to bind it to your account.'),
            const SizedBox(height: 16),
            TextField(
              controller: _deviceIdController,
              decoration: const InputDecoration(
                labelText: 'Device ID',
                hintText: 'esp32_patch_001',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: Colors.red)),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _saving ? null : _pairDevice,
              child: _saving ? const CircularProgressIndicator() : const Text('Pair Device'),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: _saving
                  ? null
                  : () {
                final id = _deviceIdController.text.trim();
                if (id.isNotEmpty) widget.onPaired(id);
              },
              child: const Text('Already Paired? Open Dashboard'),
            ),
          ],
        ),
      ),
    );
  }
}

// ===================== 3. DASHBOARD SHELL (LIVE + HISTORY) =====================
class DashboardShell extends StatefulWidget {
  final String deviceId;
  final VoidCallback onUnpair;
  const DashboardShell({super.key, required this.deviceId, required this.onUnpair});

  @override
  State<DashboardShell> createState() => _DashboardShellState();
}

class _DashboardShellState extends State<DashboardShell> {
  int _tabIndex = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      CurrentStatusTab(deviceId: widget.deviceId),
      ReadingHistoryTab(deviceId: widget.deviceId),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.deviceId),
        actions: [
          IconButton(
            tooltip: 'Switch Device',
            icon: const Icon(Icons.link_off),
            onPressed: widget.onUnpair,
          ),
          IconButton(
            tooltip: 'Sign Out',
            icon: const Icon(Icons.logout),
            onPressed: () => FirebaseAuth.instance.signOut(),
          ),
        ],
      ),
      body: pages[_tabIndex],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.sensors), label: 'Status'),
          NavigationDestination(icon: Icon(Icons.history), label: 'History'),
        ],
      ),
    );
  }
}

// ===================== 4. CURRENT STATUS DASHBOARD =====================
class CurrentStatusTab extends StatefulWidget {
  final String deviceId;
  const CurrentStatusTab({super.key, required this.deviceId});

  @override
  State<CurrentStatusTab> createState() => _CurrentStatusTabState();
}

class _CurrentStatusTabState extends State<CurrentStatusTab> {
  Timer? _pollTimer;
  Map<String, dynamic>? _latest;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _fetchLatest();
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) => _fetchLatest());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _fetchLatest() async {
    try {
      final raw = await rtdbGet('devices/${widget.deviceId}/latest');
      if (!mounted) return;
      setState(() {
        _latest = raw is Map ? Map<String, dynamic>.from(raw) : null;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  bool _isOnline(int? epochSeconds) {
    if (epochSeconds == null || epochSeconds <= 0) return false;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return (nowSec - epochSeconds).abs() <= 30;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _latest == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('Error loading data:\n$_error', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(onPressed: _fetchLatest, child: const Text('Retry')),
            ],
          ),
        ),
      );
    }
    final data = _latest;
    if (data == null) {
      return const Center(child: Text('Waiting for first ESP32 reading...'));
    }

    final ecgStatus = (data['ecgStatus'] ?? 'unknown').toString();
    final leadOff = data['leadOff'] == true;
    final signalValid = data['signalValid'] == true && !leadOff;
    final motion = (data['motion'] ?? 'unknown').toString();
    final rfidUid = (data['rfidUid'] ?? 'none').toString();
    final bpm = data['bpm'] is num ? (data['bpm'] as num).toInt() : 0;
    final temp = data['temperature'] is num ? (data['temperature'] as num).toDouble() : null;
    final humidity = data['humidity'] is num ? (data['humidity'] as num).toDouble() : null;
    final timestamp = data['timestamp'] is int ? data['timestamp'] as int : int.tryParse('${data['timestamp']}');
    final online = _isOnline(timestamp);
    final invalidSignal = !signalValid;

    final List<double> ecgSamples = [];
    if (data['ecgSamples'] is List) {
      for (final item in (data['ecgSamples'] as List)) {
        if (item is num) ecgSamples.add(item.toDouble());
      }
    }

    final timeLabel = timestamp != null && timestamp > 0
        ? DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.fromMillisecondsSinceEpoch(timestamp * 1000))
        : 'N/A';

    return RefreshIndicator(
      onRefresh: _fetchLatest,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.blueGrey.shade50,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.blueGrey.shade200),
            ),
            child: const Text(
              'ECG Signal: Prototype / Non-Diagnostic Only',
              style: TextStyle(fontWeight: FontWeight.w600),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 12),

          Card(
            child: ListTile(
              leading: Icon(
                online ? Icons.cloud_done : Icons.cloud_off,
                color: online ? Colors.green : Colors.grey,
              ),
              title: Text(online ? 'Device Online' : 'Device Offline / Locked'),
              subtitle: Text(
                online
                    ? 'Last update: $timeLabel'
                    : 'Waiting for RFID scan on patch (Last: $timeLabel)',
              ),
            ),
          ),

          if (invalidSignal)
            Card(
              color: Colors.amber.shade100,
              child: ListTile(
                leading: const Icon(Icons.warning_amber_rounded, color: Colors.deepOrange),
                title: Text(leadOff ? 'ECG Lead-Off Detected' : 'Invalid / Noisy ECG Signal'),
                subtitle: const Text('Check electrode contact and patch placement.'),
              ),
            ),

          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Buffered ECG Waveform',
                        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                      ),
                      Text(
                        data['validRatio'] != null
                            ? '${((data['validRatio'] as num) * 100).round()}% valid'
                            : '',
                        style: TextStyle(color: invalidSignal ? Colors.orange : Colors.teal),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    height: 150,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: const Color(0xFF08151E),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: (!signalValid || ecgSamples.length < 2)
                        ? const Center(
                      child: Text(
                        'Waiting for valid ECG signal...',
                        style: TextStyle(color: Colors.white70),
                      ),
                    )
                        : CustomPaint(
                      painter: EcgWaveformPainter(ecgSamples),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Status: $ecgStatus • Mean ADC: ${data['adcMean'] ?? '--'}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),

          Row(
            children: [
              Expanded(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Prototype BPM', style: TextStyle(fontSize: 12, color: Colors.grey)),
                        const SizedBox(height: 6),
                        Text(
                          (signalValid && bpm > 0) ? '$bpm BPM' : '--',
                          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.teal),
                        ),
                        const Text('Non-diagnostic', style: TextStyle(fontSize: 11, color: Colors.grey)),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('SHT3X Temp / RH', style: TextStyle(fontSize: 12, color: Colors.grey)),
                        const SizedBox(height: 6),
                        Text(
                          temp != null ? '${temp.toStringAsFixed(1)} °C' : '-- °C',
                          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.blue),
                        ),
                        Text(
                          humidity != null ? '${humidity.toStringAsFixed(1)} % RH' : '-- % RH',
                          style: const TextStyle(fontSize: 11, color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),

          Card(
            child: ListTile(
              leading: Icon(
                motion == 'possible_fall' ? Icons.warning : Icons.directions_run,
                color: motion == 'possible_fall' ? Colors.red : null,
              ),
              title: const Text('Motion (MPU6050)'),
              subtitle: Text(motion),
            ),
          ),

          Card(
            child: ListTile(
              leading: Icon(
                rfidUid == 'none' ? Icons.lock_outline : Icons.verified_user,
                color: rfidUid == 'none' ? Colors.orange : Colors.teal,
              ),
              title: const Text('RFID Card Status'),
              subtitle: Text(
                rfidUid == 'none'
                    ? 'Locked — Scan RFID card on patch'
                    : 'Unlocked • UID: $rfidUid',
              ),
            ),
          ),

          // Non-Diagnostic Session Summary Card
          Card(
            color: Colors.teal.shade50,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.summarize_outlined, color: Colors.teal),
                      SizedBox(width: 8),
                      Text(
                        'Session Summary (Non-Diagnostic)',
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    !online
                        ? '• Device is currently offline; showing last recorded snapshot.'
                        : (leadOff
                        ? '• ECG leads appear disconnected; recheck electrode contact.'
                        : (!signalValid
                        ? '• ECG signal is noisy or saturated; keep still and check patch placement.'
                        : '• ECG signal captured cleanly (${data['validRatio'] != null ? ((data['validRatio'] as num) * 100).round() : 0}% valid samples).')),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    (signalValid && bpm > 0)
                        ? '• Prototype BPM estimate: $bpm BPM (reference only).'
                        : '• Prototype BPM: unavailable until a clean signal window is captured.',
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '• Environment & Motion: ${temp != null ? "${temp.toStringAsFixed(1)} °C" : "-- °C"}, ${humidity != null ? "${humidity.toStringAsFixed(1)} % RH" : "-- % RH"} • Motion: $motion.',
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Note: Prototype telemetry summary only — not for medical diagnosis or health claims.',
                    style: TextStyle(fontSize: 11, color: Colors.black54, fontStyle: FontStyle.italic),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class EcgWaveformPainter extends CustomPainter {
  final List<double> samples;
  EcgWaveformPainter(this.samples);

  void _drawLabel(Canvas canvas, String text, Offset offset, {TextAlign align = TextAlign.left}) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10),
      ),
      textAlign: align,
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, offset);
  }

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 36.0;
    const rightPad = 8.0;
    const topPad = 10.0;
    const bottomPad = 20.0;

    final plotW = size.width - leftPad - rightPad;
    final plotH = size.height - topPad - bottomPad;

    final gridPaint = Paint()
      ..color = const Color(0xFF18313B)
      ..strokeWidth = 1;

    for (double x = leftPad; x <= size.width - rightPad; x += 24) {
      canvas.drawLine(Offset(x, topPad), Offset(x, size.height - bottomPad), gridPaint);
    }
    for (double y = topPad; y <= size.height - bottomPad; y += 24) {
      canvas.drawLine(Offset(leftPad, y), Offset(size.width - rightPad, y), gridPaint);
    }

    if (samples.length < 2) return;

    double minVal = samples.reduce(math.min);
    double maxVal = samples.reduce(math.max);
    final midVal = (minVal + maxVal) / 2.0;
    final range = math.max(maxVal - minVal, 30.0);

    // Y-axis ADC labels
    _drawLabel(canvas, maxVal.round().toString(), const Offset(4, topPad - 2));
    _drawLabel(canvas, midVal.round().toString(), Offset(4, topPad + plotH / 2 - 6));
    _drawLabel(canvas, minVal.round().toString(), Offset(4, size.height - bottomPad - 10));

    // X-axis time labels (1.0s buffered window)
    _drawLabel(canvas, '0.0s', Offset(leftPad, size.height - 15));
    _drawLabel(canvas, '0.5s', Offset(leftPad + plotW / 2 - 10, size.height - 15));
    _drawLabel(canvas, '1.0s', Offset(size.width - rightPad - 24, size.height - 15));

    final path = Path();
    for (int i = 0; i < samples.length; i++) {
      final x = leftPad + (i / (samples.length - 1)) * plotW;
      final norm = (samples[i] - minVal) / range;
      final y = (size.height - bottomPad) - norm * plotH;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    final linePaint = Paint()
      ..color = const Color(0xFF32D6A0)
      ..strokeWidth = 2.2
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(path, linePaint);
  }

  @override
  bool shouldRepaint(covariant EcgWaveformPainter oldDelegate) => oldDelegate.samples != samples;
}

// ===================== 5. READING HISTORY TAB =====================
class ReadingHistoryTab extends StatefulWidget {
  final String deviceId;
  const ReadingHistoryTab({super.key, required this.deviceId});

  @override
  State<ReadingHistoryTab> createState() => _ReadingHistoryTabState();
}

class _ReadingHistoryTabState extends State<ReadingHistoryTab> {
  String get _todayKey => DateFormat('yyyy-MM-dd').format(DateTime.now());
  Map<String, dynamic>? _history;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    try {
      final raw = await rtdbGet('devices/${widget.deviceId}/history/$_todayKey');
      if (!mounted) return;
      setState(() {
        _history = raw is Map ? Map<String, dynamic>.from(raw) : null;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(child: Text('Error: $_error'));
    }
    if (_history == null || _history!.isEmpty) {
      return Center(child: Text('No history entries for $_todayKey yet.'));
    }

    final keys = _history!.keys.toList()..sort((a, b) => b.compareTo(a));

    return RefreshIndicator(
      onRefresh: _loadHistory,
      child: ListView.separated(
        padding: const EdgeInsets.all(12),
        itemCount: keys.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final entry = Map<String, dynamic>.from(_history![keys[index]] as Map);
          final ts = entry['timestamp'] is int ? entry['timestamp'] as int : int.tryParse(keys[index]);
          final timeStr = ts != null && ts > 0
              ? DateFormat('HH:mm:ss').format(DateTime.fromMillisecondsSinceEpoch(ts * 1000))
              : keys[index];
          final leadOff = entry['leadOff'] == true;
          final tempStr = entry['temperature'] != null ? '${entry['temperature']}°C' : '--';

          return ListTile(
            leading: Icon(
              leadOff ? Icons.link_off : Icons.check_circle_outline,
              color: leadOff ? Colors.orange : Colors.teal,
            ),
            title: Text('${entry['ecgStatus']} • $tempStr • ${entry['motion']}'),
            subtitle: Text('RFID: ${entry['rfidUid']} • $timeStr'),
          );
        },
      ),
    );
  }
}
