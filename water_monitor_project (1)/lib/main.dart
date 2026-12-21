import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const ink = Color(0xFF0B3B4A);
const paper = Color(0xFFF3F7F8);
const clean = Color(0xFF1B8A8F);
const warn = Color(0xFFC98A1B);
const dirty = Color(0xFF9C4A2F);

void main() => runApp(MaterialApp(
      title: 'Water Monitor',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: clean),
          scaffoldBackgroundColor: paper),
      home: const Home(),
    ));

class Reading {
  final String location, status;
  final int score;
  final double ph, turbV;
  Reading(this.location, this.status, this.score, this.ph, this.turbV);

  factory Reading.fromJson(Map<String, dynamic> j) => Reading(
      j['location'].toString(),
      j['status'].toString(),
      (j['score'] as num).toInt().clamp(0, 100),
      (j['ph'] as num).toDouble(),
      (j['turbV'] as num).toDouble());

  bool get fault => status.startsWith('SENSOR');

  Color get color {
    if (fault || status == 'WARNING') return warn;
    return status == 'POLLUTED' ? dirty : clean;
  }

  String get label {
    if (fault) return 'Check the sensor wiring';
    if (status == 'POLLUTED') return 'Polluted water';
    if (status == 'WARNING') return 'Needs attention';
    if (status == 'NORMAL') return 'Readings normal';
    return 'Starting up';
  }
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  String ip = '';
  bool demo = false, busy = false, online = false;
  int source = 0; // changes when settings change, so old replies are ignored
  Reading? now;
  Timer? timer;
  final history = <int>[];
  final events = <String>[];
  final random = Random();
  int demoScore = 15;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    ip = prefs.getString('ip') ?? '';
    timer = Timer.periodic(const Duration(seconds: 2), (_) => poll());
    setState(() {});
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> poll() async {
    if (demo) {
      demoScore = (demoScore + random.nextInt(25) - 10).clamp(0, 100);
      final s = demoScore >= 50 ? 'POLLUTED' : demoScore >= 25 ? 'WARNING' : 'NORMAL';
      add(Reading('Demo river', s, demoScore, 7.2 + demoScore / 50, 4.1 - demoScore * 0.016));
      return;
    }
    if (ip.isEmpty || busy) return;
    busy = true;
    final asked = source;
    try {
      final res = await http
          .get(Uri.parse('http://$ip/data'))
          .timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) throw Exception('Bad reply');
      final r = Reading.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
      if (mounted && asked == source) add(r);
    } catch (_) {
      if (mounted && asked == source) setState(() => online = false);
    } finally {
      busy = false;
    }
  }

  void add(Reading r) {
    if (r.status != now?.status) {
      final time = TimeOfDay.now().format(context);
      events.insert(0, '$time   ${r.label} (${r.score}%)');
      if (events.length > 20) events.removeLast();
      if (r.status == 'POLLUTED') HapticFeedback.vibrate();
    }
    setState(() {
      now = r;
      online = true;
      if (!r.fault) history.add(r.score);
      if (history.length > 60) history.removeAt(0);
    });
  }

  void reset() {
    source++;
    setState(() {
      now = null;
      online = false;
      history.clear();
      events.clear();
    });
  }

  Future<void> editIp() async {
    var text = ip;
    final result = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('ESP32 address'),
        content: TextFormField(
          initialValue: ip,
          onChanged: (v) => text = v,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(hintText: '192.168.1.50'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, text), child: const Text('Save')),
        ],
      ),
    );
    if (result == null || !mounted) return;
    ip = result.trim().replaceFirst(RegExp(r'^https?://'), '').split('/').first;
    demo = false;
    reset();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('ip', ip);
  }

  String get connection {
    if (demo) return 'Demo data, not real readings';
    if (ip.isEmpty) return 'Tap settings and enter the ESP32 address';
    if (online) return 'Live';
    return 'Not connected. Check Wi-Fi and address';
  }

  @override
  Widget build(BuildContext context) {
    final r = now;
    final color = r == null || !online ? Colors.blueGrey : r.color;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: paper,
        foregroundColor: ink,
        title: Text(r?.location ?? 'Water Monitor'),
        actions: [
          IconButton(
              tooltip: 'Demo mode',
              icon: Icon(demo ? Icons.stop_circle_outlined : Icons.play_circle_outline),
              onPressed: () {
                demo = !demo;
                reset();
              }),
          IconButton(tooltip: 'Settings', icon: const Icon(Icons.settings_outlined), onPressed: editIp),
        ],
      ),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(24), children: [
          Text(connection, textAlign: TextAlign.center),
          const SizedBox(height: 24),
          Center(child: tank(r, color)),
          const SizedBox(height: 16),
          Text(r == null ? 'Waiting for data' : online ? r.label : 'Last reading: ${r.label}',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: color)),
          const SizedBox(height: 24),
          Row(children: [
            value('pH', r == null || r.fault ? '--' : r.ph.toStringAsFixed(1)),
            value('Turbidity signal', r == null || r.fault ? '--' : '${r.turbV.toStringAsFixed(2)} V'),
          ]),
          heading('Pollution score trend'),
          SizedBox(height: 90, child: CustomPaint(painter: Trend(List.of(history)))),
          heading('Status changes'),
          if (events.isEmpty) const Text('Changes will appear here.'),
          for (final e in events)
            Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text(e)),
          const SizedBox(height: 24),
          const Text('Screening result only. Confirm with a lab test.',
              style: TextStyle(color: Colors.blueGrey)),
        ]),
      ),
    );
  }

  // A round sample jar that fills as the pollution score rises
  Widget tank(Reading? r, Color color) {
    final score = r == null || r.fault ? 0 : r.score;
    return Container(
      width: 220,
      height: 220,
      decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white,
          border: Border.all(color: color, width: 4)),
      clipBehavior: Clip.antiAlias,
      child: Stack(alignment: Alignment.center, children: [
        Align(
          alignment: Alignment.bottomCenter,
          child: AnimatedContainer(
              duration: const Duration(milliseconds: 600),
              height: 220 * score / 100,
              width: 220,
              color: color.withAlpha(70)),
        ),
        Text(r == null || r.fault ? '--' : '$score%',
            style: const TextStyle(fontSize: 56, fontWeight: FontWeight.w300, color: ink)),
      ]),
    );
  }

  Widget value(String name, String text) => Expanded(
        child: Column(children: [
          Text(text, style: const TextStyle(fontSize: 28, color: ink)),
          Text(name),
        ]),
      );

  Widget heading(String text) => Padding(
        padding: const EdgeInsets.only(top: 32, bottom: 12),
        child: Text(text,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: ink)),
      );
}

class Trend extends CustomPainter {
  final List<int> data;
  Trend(this.data);

  @override
  void paint(Canvas canvas, Size size) {
    double y(num v) => size.height * (1 - v / 100);
    final line = Paint()
      ..color = dirty.withAlpha(90)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, y(50)), Offset(size.width, y(50)), line); // alert level
    canvas.drawLine(Offset(0, size.height), Offset(size.width, size.height), line);
    final pen = Paint()
      ..color = ink
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;
    final path = Path();
    for (var i = 0; i < data.length; i++) {
      final x = size.width * i / 59;
      i == 0 ? path.moveTo(x, y(data[i])) : path.lineTo(x, y(data[i]));
    }
    canvas.drawPath(path, pen);
  }

  @override
  bool shouldRepaint(Trend old) => true;
}
