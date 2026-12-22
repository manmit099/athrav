import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const WaterMonitorApp());
}

const Color backgroundColor = Color(0xFFF3F7F8);
const Color inkColor = Color(0xFF0B3B4A);
const Color tealColor = Color(0xFF1B8A8F);
const Color amberColor = Color(0xFFC98A1B);
const Color pollutedColor = Color(0xFF9C4A2F);

class WaterMonitorApp extends StatelessWidget {
  const WaterMonitorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Water Monitor',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: backgroundColor,
        colorScheme: ColorScheme.fromSeed(
          seedColor: tealColor,
          primary: tealColor,
          surface: backgroundColor,
        ),
      ),
      home: const WaterHomePage(),
    );
  }
}

class WaterReading {
  final String location;
  final String status;
  final int score;
  final double ph;
  final double phV;
  final double turbV;

  const WaterReading({
    required this.location,
    required this.status,
    required this.score,
    required this.ph,
    required this.phV,
    required this.turbV,
  });

  factory WaterReading.fromJson(Map<String, dynamic> json) {
    double number(dynamic value, double fallback) {
      if (value is num) return value.toDouble();
      return double.tryParse(value?.toString() ?? '') ?? fallback;
    }

    final rawScore = number(json['score'], 0).round();
    final rawStatus = json['status']?.toString() ?? 'Starting';

    const validStatuses = [
      'NORMAL',
      'WARNING',
      'POLLUTED',
      'SENSOR FAULT - check wiring',
      'Starting',
    ];

    return WaterReading(
      location: json['location']?.toString() ?? 'River monitoring point',
      status: validStatuses.contains(rawStatus) ? rawStatus : 'Starting',
      score: rawScore.clamp(0, 100).toInt(),
      ph: number(json['ph'], 7.0),
      phV: number(json['phV'], 0),
      turbV: number(json['turbV'], 0),
    );
  }
}

class StatusEvent {
  final String status;
  final DateTime time;

  const StatusEvent(this.status, this.time);
}

class WaterHomePage extends StatefulWidget {
  const WaterHomePage({super.key});

  @override
  State<WaterHomePage> createState() => _WaterHomePageState();
}

class _WaterHomePageState extends State<WaterHomePage> {
  WaterReading reading = const WaterReading(
    location: 'Waiting for ESP32',
    status: 'Starting',
    score: 0,
    ph: 0,
    phV: 0,
    turbV: 0,
  );

  final List<int> scores = [];
  final List<StatusEvent> events = [];

  Timer? pollingTimer;
  Timer? demoTimer;

  String ipAddress = '';
  String connection = 'Enter address';

  bool demoMode = false;
  bool loading = true;
  bool requestInFlight = false;

  int generation = 0;
  String? previousStatus;

  @override
  void initState() {
    super.initState();
    loadSettings();
  }

  Future<void> loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedIp = prefs.getString('esp32_ip') ?? '';

      if (!mounted) return;

      setState(() {
        ipAddress = savedIp;
        connection = savedIp.isEmpty ? 'Enter address' : 'Not connected';
        loading = false;
      });

      if (savedIp.isNotEmpty) startPolling();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        loading = false;
        connection = 'Enter address';
      });
    }
  }

  String cleanIp(String value) {
    var result = value.trim();
    result = result.replaceFirst(
      RegExp(r'^https?://', caseSensitive: false),
      '',
    );
    result = result.split('/').first;
    result = result.split('?').first;
    result = result.split('#').first;
    return result.trim();
  }

  void startPolling() {
    pollingTimer?.cancel();
    demoTimer?.cancel();

    if (demoMode || ipAddress.isEmpty) return;

    pollingTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => fetchReading(),
    );
    fetchReading();
  }

  Future<void> fetchReading() async {
    if (!mounted ||
        demoMode ||
        ipAddress.isEmpty ||
        requestInFlight) {
      return;
    }

    final requestGeneration = generation;
    final requestIp = ipAddress;
    requestInFlight = true;

    try {
      final uri = Uri.parse('http://$requestIp/data');
      final response = await http
          .get(uri)
          .timeout(const Duration(seconds: 5));

      if (!mounted || requestGeneration != generation) return;

      if (response.statusCode != 200) {
        setConnection('Not connected');
        return;
      }

      final dynamic decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        setConnection('Not connected');
        return;
      }

      final newReading = WaterReading.fromJson(decoded);
      if (!mounted || requestGeneration != generation) return;

      setState(() => connection = 'Live');
      updateReading(newReading);
    } catch (_) {
      if (!mounted || requestGeneration != generation) return;
      setConnection('Not connected');
    } finally {
      requestInFlight = false;
    }
  }

  void setConnection(String value) {
    if (!mounted) return;
    setState(() => connection = value);
  }

  void updateReading(WaterReading newReading) {
    if (!mounted) return;

    if (previousStatus != newReading.status) {
      previousStatus = newReading.status;
      events.insert(0, StatusEvent(newReading.status, DateTime.now()));

      if (events.length > 20) events.removeLast();

      if (newReading.status == 'POLLUTED') {
        HapticFeedback.vibrate();
      }
    }

    setState(() {
      reading = newReading;
      scores.add(newReading.score);
      if (scores.length > 60) scores.removeAt(0);
    });
  }

  Future<void> saveIp(String value) async {
    final cleaned = cleanIp(value);

    generation++;
    pollingTimer?.cancel();
    demoTimer?.cancel();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('esp32_ip', cleaned);
    } catch (_) {
      if (!mounted) return;
      setState(() => connection = 'Not connected');
      return;
    }

    if (!mounted) return;

    setState(() {
      ipAddress = cleaned;
      demoMode = false;
      previousStatus = null;
      connection = cleaned.isEmpty ? 'Enter address' : 'Not connected';
      reading = const WaterReading(
        location: 'Waiting for ESP32',
        status: 'Starting',
        score: 0,
        ph: 0,
        phV: 0,
        turbV: 0,
      );
      scores.clear();
      events.clear();
    });

    startPolling();
  }

  void toggleDemo() {
    generation++;
    pollingTimer?.cancel();
    demoTimer?.cancel();

    if (!mounted) return;

    if (demoMode) {
      setState(() {
        demoMode = false;
        connection = ipAddress.isEmpty ? 'Enter address' : 'Not connected';
        previousStatus = null;
      });
      startPolling();
      return;
    }

    setState(() {
      demoMode = true;
      connection = 'Demo';
      previousStatus = null;
      scores.clear();
      events.clear();
    });

    var counter = 0;

    void generateDemo() {
      if (!mounted || !demoMode) return;

      counter++;
      final int score;

      if (counter % 15 < 5) {
        score = 12 + counter % 10;
      } else if (counter % 15 < 10) {
        score = 35 + counter % 12;
      } else {
        score = 65 + counter % 25;
      }

      final String status;
      if (score >= 60) {
        status = 'POLLUTED';
      } else if (score >= 30) {
        status = 'WARNING';
      } else {
        status = 'NORMAL';
      }

      updateReading(
        WaterReading(
          location: 'Demo River Point',
          status: status,
          score: score,
          ph: 7.1 + math.sin(counter / 3) * 0.3,
          phV: 2.5,
          turbV: 3.5 + math.sin(counter / 2) * 0.4,
        ),
      );
    }

    generateDemo();
    demoTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => generateDemo(),
    );
  }

  Future<void> showSettings() async {
    final controller = TextEditingController(text: ipAddress);

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text(
          'ESP32 Settings',
          style: TextStyle(
            color: inkColor,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            labelText: 'ESP32 IP address',
            hintText: '192.168.1.100',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            helperText: 'Example: 192.168.1.100',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final value = controller.text.trim();
              Navigator.pop(dialogContext);
              saveIp(value);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    controller.dispose();
  }

  Color get statusColor {
    switch (reading.status) {
      case 'NORMAL':
        return tealColor;
      case 'WARNING':
      case 'Starting':
        return amberColor;
      case 'POLLUTED':
        return pollutedColor;
      default:
        return amberColor;
    }
  }

  bool get sensorFault =>
      reading.status.toUpperCase().startsWith('SENSOR FAULT');

  String get displayedStatus {
    if (reading.status == 'Starting') return 'STARTING';
    if (sensorFault) return 'SENSOR FAULT';
    return reading.status;
  }

  String get phText {
    if (sensorFault || reading.status == 'Starting') return '--';
    return reading.ph.toStringAsFixed(2);
  }

  String get turbText {
    if (sensorFault || reading.status == 'Starting') return '--';
    return '${reading.turbV.toStringAsFixed(2)} V';
  }

  @override
  void dispose() {
    pollingTimer?.cancel();
    demoTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.water_drop, color: tealColor, size: 27),
            SizedBox(width: 9),
            Text(
              'Water Monitor',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 21,
                color: inkColor,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: showSettings,
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'ESP32 Settings',
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    connectionCard(),
                    const SizedBox(height: 22),
                    locationHeader(),
                    const SizedBox(height: 22),
                    jarCard(),
                    const SizedBox(height: 22),
                    readingsSection(),
                    const SizedBox(height: 22),
                    trendSection(),
                    const SizedBox(height: 22),
                    historySection(),
                    const SizedBox(height: 22),
                    demoButton(),
                    const SizedBox(height: 20),
                    footer(),
                  ],
                ),
              ),
            ),
    );
  }

  Widget connectionCard() {
    final live = connection == 'Live';
    final color = live
        ? tealColor
        : connection == 'Demo'
            ? amberColor
            : Colors.blueGrey;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(15),
      ),
      child: Row(
        children: [
          Icon(live ? Icons.wifi : Icons.wifi_off, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'CONNECTION',
                  style: TextStyle(
                    fontSize: 10,
                    color: Colors.blueGrey,
                    letterSpacing: 1.2,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  connection,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          if (!live && connection != 'Demo')
            IconButton(
              onPressed: showSettings,
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Enter ESP32 address',
            ),
        ],
      ),
    );
  }

  Widget locationHeader() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'RIVER WATER QUALITY',
          style: TextStyle(
            color: Colors.blueGrey,
            fontWeight: FontWeight.bold,
            letterSpacing: 1.5,
            fontSize: 11,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          reading.location,
          style: const TextStyle(
            color: inkColor,
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }

  Widget jarCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        children: [
          const Text(
            'POLLUTION SCREENING SCORE',
            style: TextStyle(
              color: Colors.blueGrey,
              letterSpacing: 1.1,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 22),
          Container(
            width: 185,
            height: 220,
            decoration: BoxDecoration(
              border: Border.all(
                color: tealColor.withValues(alpha: 0.65),
                width: 4,
              ),
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(38),
                top: Radius.circular(22),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 700),
                      height: 220 * reading.score / 100,
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.35),
                      ),
                    ),
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${reading.score}',
                      style: const TextStyle(
                        color: inkColor,
                        fontSize: 54,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const Text(
                      'OUT OF 100',
                      style: TextStyle(
                        color: inkColor,
                        fontSize: 11,
                        letterSpacing: 1,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
            decoration: BoxDecoration(
              color: statusColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(30),
            ),
            child: Text(
              displayedStatus,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: statusColor,
                fontWeight: FontWeight.bold,
                fontSize: 15,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            sensorFault
                ? 'Check sensor connections'
                : 'Higher scores indicate greater screening concern',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.blueGrey, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget readingsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'LIVE SENSOR READINGS',
          style: TextStyle(
            color: inkColor,
            fontSize: 15,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.8,
          ),
        ),
        const SizedBox(height: 13),
        Row(
          children: [
            Expanded(
              child: readingCard(
                icon: Icons.science_outlined,
                title: 'pH VALUE',
                value: phText,
                subtitle: 'pH sensor',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: readingCard(
                icon: Icons.opacity,
                title: 'TURBIDITY',
                value: turbText,
                subtitle: 'Sensor voltage',
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: readingCard(
                icon: Icons.bolt_outlined,
                title: 'pH VOLTAGE',
                value: sensorFault || reading.status == 'Starting'
                    ? '--'
                    : '${reading.phV.toStringAsFixed(2)} V',
                subtitle: 'Sensor output',
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(child: SizedBox()),
          ],
        ),
      ],
    );
  }

  Widget readingCard({
    required IconData icon,
    required String title,
    required String value,
    required String subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(17),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: tealColor, size: 23),
          const SizedBox(height: 13),
          Text(
            title,
            style: const TextStyle(
              fontSize: 10,
              color: Colors.blueGrey,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.7,
            ),
          ),
          const SizedBox(height: 5),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 25,
                color: inkColor,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: const TextStyle(color: Colors.blueGrey, fontSize: 10),
          ),
        ],
      ),
    );
  }

  Widget trendSection() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(19),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'POLLUTION TREND',
            style: TextStyle(
              color: inkColor,
              fontSize: 15,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 5),
          const Text(
            'Last 60 readings  •  Alert level: 50',
            style: TextStyle(color: Colors.blueGrey, fontSize: 11),
          ),
          const SizedBox(height: 20),
          SizedBox(
            height: 170,
            width: double.infinity,
            child: CustomPaint(
              painter: TrendPainter(List<int>.from(scores)),
            ),
          ),
          const SizedBox(height: 8),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('OLDER', style: TextStyle(fontSize: 9, color: Colors.blueGrey)),
              Text('LATEST', style: TextStyle(fontSize: 9, color: Colors.blueGrey)),
            ],
          ),
        ],
      ),
    );
  }

  Widget historySection() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(19),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'STATUS HISTORY',
            style: TextStyle(
              color: inkColor,
              fontSize: 15,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 15),
          if (events.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 15),
              child: Text(
                'No status changes recorded yet.',
                style: TextStyle(color: Colors.blueGrey, fontSize: 12),
              ),
            )
          else
            ...events.map((event) {
              final color = event.status == 'NORMAL'
                  ? tealColor
                  : event.status == 'POLLUTED'
                      ? pollutedColor
                      : amberColor;

              final time =
                  '${event.time.hour.toString().padLeft(2, '0')}:'
                  '${event.time.minute.toString().padLeft(2, '0')}:'
                  '${event.time.second.toString().padLeft(2, '0')}';

              return Padding(
                padding: const EdgeInsets.only(bottom: 13),
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        event.status,
                        style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    Text(
                      time,
                      style: const TextStyle(
                        color: Colors.blueGrey,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget demoButton() {
    return SizedBox(
      width: double.infinity,
      height: 53,
      child: OutlinedButton.icon(
        onPressed: toggleDemo,
        icon: Icon(
          demoMode ? Icons.stop_circle_outlined : Icons.play_circle_outline,
        ),
        label: Text(
          demoMode ? 'Stop Demo Mode' : 'Start Demo Mode',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        style: OutlinedButton.styleFrom(
          foregroundColor: tealColor,
          side: const BorderSide(color: tealColor),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
        ),
      ),
    );
  }

  Widget footer() {
    return const Center(
      child: Text(
        'Screening result only. Confirm with a lab test.',
        textAlign: TextAlign.center,
        style: TextStyle(color: Colors.blueGrey, fontSize: 11),
      ),
    );
  }
}

class TrendPainter extends CustomPainter {
  final List<int> values;

  TrendPainter(this.values);

  @override
  void paint(Canvas canvas, Size size) {
    const left = 25.0;
    const right = 8.0;
    const top = 10.0;
    const bottom = 15.0;

    final width = size.width - left - right;
    final height = size.height - top - bottom;

    final gridPaint = Paint()
      ..color = const Color(0xFFE6EFF0)
      ..strokeWidth = 1;

    const textStyle = TextStyle(color: Colors.blueGrey, fontSize: 9);

    for (var i = 0; i <= 4; i++) {
      final y = top + height * i / 4;

      canvas.drawLine(
        Offset(left, y),
        Offset(size.width - right, y),
        gridPaint,
      );

      final label = TextPainter(
        text: TextSpan(text: '${100 - i * 25}', style: textStyle),
        textDirection: TextDirection.ltr,
      )..layout();

      label.paint(canvas, Offset(0, y - 6));
    }

    final alertY = top + height * 0.5;
    final alertPaint = Paint()
      ..color = amberColor
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke;

    final dashPath = Path();
    for (double x = left; x < size.width - right; x += 10) {
      dashPath.moveTo(x, alertY);
      dashPath.lineTo(math.min(x + 5, size.width - right), alertY);
    }
    canvas.drawPath(dashPath, alertPaint);

    if (values.isEmpty) return;

    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = values.length == 1
          ? left + width / 2
          : left + width * i / (values.length - 1);
      final y = top + height * (1 - values[i] / 100);

      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    final linePaint = Paint()
      ..color = tealColor
      ..strokeWidth = 2.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    canvas.drawPath(path, linePaint);

    final lastY = top + height * (1 - values.last / 100);
    canvas.drawCircle(
      Offset(size.width - right, lastY),
      4,
      Paint()..color = tealColor,
    );
  }

  @override
  bool shouldRepaint(covariant TrendPainter oldDelegate) {
    return !identical(values, oldDelegate.values);
  }
}
