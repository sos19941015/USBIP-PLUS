import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

void main() => runApp(const UsbIpApp());

class UsbIpApp extends StatelessWidget {
  const UsbIpApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'USB/IP 管理',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xff087f8c),
            brightness: Brightness.light,
          ),
          useMaterial3: true,
          scaffoldBackgroundColor: const Color(0xfff5f7f7),
          appBarTheme: const AppBarTheme(
            backgroundColor: Color(0xfff5f7f7),
            surfaceTintColor: Colors.transparent,
          ),
        ),
        home: const ManagerPage(),
      );
}

class UsbDevice {
  const UsbDevice({
    required this.busid,
    required this.identity,
    required this.name,
    required this.enabled,
    required this.bound,
  });

  final String busid;
  final String identity;
  final String name;
  final bool enabled;
  final bool bound;

  factory UsbDevice.fromJson(Map<String, dynamic> json) => UsbDevice(
        busid: json['busid'] as String,
        identity: json['identity'] as String,
        name: json['name'] as String,
        enabled: json['enabled'] as bool,
        bound: json['bound'] as bool,
      );
}

class ManagerPage extends StatefulWidget {
  const ManagerPage({super.key});

  @override
  State<ManagerPage> createState() => _ManagerPageState();
}

class _ManagerPageState extends State<ManagerPage> {
  final _search = TextEditingController();
  String? _error;
  bool _busy = false;
  bool _dirty = false;
  String _query = '';
  Map<String, dynamic>? _status;
  Set<String> _selected = {};
  Set<String> _offlineSelected = {};

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Uri _uri(String path) => Uri.base.resolve(path);

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final headers = <String, String>{'Content-Type': 'application/json'};
    final response = switch (method) {
      'GET' => await http.get(_uri(path), headers: headers),
      _ =>
        await http.post(_uri(path), headers: headers, body: jsonEncode(body)),
    };
    final decoded = response.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(decoded['error'] ?? 'HTTP ${response.statusCode}');
    }
    return decoded;
  }

  String _friendly(Object error) =>
      error.toString().replaceFirst('Exception: ', '');

  Future<void> _refresh() async {
    try {
      final result = await _request('GET', '/api/status');
      final devices = (result['devices'] as List<dynamic>)
          .map((item) => UsbDevice.fromJson(item as Map<String, dynamic>))
          .toList();
      final offline = (result['offline'] as List<dynamic>? ?? const [])
          .cast<String>()
          .toSet();
      if (!mounted) return;
      final previousDevices =
          (_status?['devices'] as List<dynamic>? ?? const [])
              .map((item) => (item as Map<String, dynamic>)['busid'] as String)
              .toSet();
      final previousOffline =
          (_status?['offline'] as List<dynamic>? ?? const [])
              .cast<String>()
              .toSet();
      final selected = devices
          .where((device) => device.enabled)
          .map((device) => device.busid)
          .toSet();
      final selectedOffline = offline.toSet();
      if (_dirty) {
        for (final device in devices) {
          if (previousDevices.contains(device.busid)) {
            if (_selected.contains(device.busid)) {
              selected.add(device.busid);
            } else {
              selected.remove(device.busid);
            }
          }
        }
        for (final identity in offline) {
          if (previousOffline.contains(identity) &&
              !_offlineSelected.contains(identity)) {
            selectedOffline.remove(identity);
          }
        }
      }
      setState(() {
        _status = result;
        _selected = selected;
        _offlineSelected = selectedOffline;
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = _friendly(error));
    }
  }

  Future<void> _service(String action) async {
    await _run(
        () => _request('POST', '/api/service', body: {'action': action}));
  }

  Future<void> _saveDevices() async {
    await _run(
        () => _request('POST', '/api/devices', body: {
              'busids': _selected.toList(),
              'keep_offline': _offlineSelected.toList(),
            }),
        clearDirty: true);
  }

  Future<void> _run(Future<Map<String, dynamic>> Function() action,
      {bool clearDirty = false}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await action();
      if (clearDirty) _dirty = false;
      await _refresh();
      final warnings = (result['warnings'] as List<dynamic>? ?? const [])
          .map((item) => item.toString())
          .toList();
      if (mounted && warnings.isNotEmpty) {
        setState(() => _error = warnings.join('\n'));
      }
    } catch (error) {
      if (mounted) setState(() => _error = _friendly(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    return Scaffold(
      appBar: AppBar(
        title: const Text('USB/IP 管理'),
        actions: [
          IconButton(
            tooltip: '重新掃描裝置',
            onPressed: _busy ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1040),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
            children: [
              if (_error != null) _errorBanner(_error!),
              _serviceSection(status),
              const SizedBox(height: 28),
              _deviceSection(status),
              const SizedBox(height: 28),
              _exportsSection(status),
            ],
          ),
        ),
      ),
    );
  }

  Widget _errorBanner(String message) => Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.errorContainer,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(message,
            style: TextStyle(
                color: Theme.of(context).colorScheme.onErrorContainer)),
      );

  Widget _serviceSection(Map<String, dynamic>? status) {
    final active = status?['active'] == true;
    final enabled = status?['enabled'] == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('伺服器', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 14),
        Row(
          children: [
            Icon(active ? Icons.check_circle : Icons.pause_circle,
                color: active ? Colors.green.shade700 : Colors.orange.shade800),
            const SizedBox(width: 10),
            Expanded(
              child: Text(status == null
                  ? '讀取狀態中'
                  : '${active ? '執行中' : '已停止'} · 開機自動啟動${enabled ? '已開啟' : '未開啟'}'),
            ),
            IconButton(
              tooltip: '啟動',
              onPressed: _busy ? null : () => _service('start'),
              icon: const Icon(Icons.play_arrow),
            ),
            IconButton(
              tooltip: '重新啟動',
              onPressed: _busy ? null : () => _service('restart'),
              icon: const Icon(Icons.restart_alt),
            ),
            IconButton(
              tooltip: '重新載入規則與服務',
              onPressed: _busy ? null : () => _service('reload'),
              icon: const Icon(Icons.sync),
            ),
            IconButton(
              tooltip: '停止',
              onPressed: _busy ? null : () => _service('stop'),
              icon: const Icon(Icons.stop),
            ),
          ],
        ),
      ],
    );
  }

  Widget _deviceSection(Map<String, dynamic>? status) {
    final allDevices = (status?['devices'] as List<dynamic>? ?? const [])
        .map((item) => UsbDevice.fromJson(item as Map<String, dynamic>))
        .toList();
    final allOffline =
        (status?['offline'] as List<dynamic>? ?? const []).cast<String>();
    final query = _query.trim().toLowerCase();
    final devices = allDevices
        .where((device) =>
            query.isEmpty ||
            '${device.name} ${device.busid} ${device.identity}'
                .toLowerCase()
                .contains(query))
        .toList();
    final offline = allOffline
        .where((identity) =>
            query.isEmpty || identity.toLowerCase().contains(query))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child:
                  Text('自動綁定裝置', style: Theme.of(context).textTheme.titleLarge),
            ),
            FilledButton.icon(
              onPressed: _busy || !_dirty ? null : _saveDevices,
              icon: const Icon(Icons.save),
              label: const Text('儲存'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        const Text('儲存後，裝置重新插入或伺服器重啟時會依裝置識別資料嘗試 bind。'),
        const SizedBox(height: 10),
        TextField(
          controller: _search,
          onChanged: (value) => setState(() => _query = value),
          decoration: InputDecoration(
            labelText: '搜尋裝置',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: '清除搜尋',
                    onPressed: () => setState(() {
                      _search.clear();
                      _query = '';
                    }),
                    icon: const Icon(Icons.close),
                  ),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        if (status == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Text('正在搜尋 USB 裝置…'),
          )
        else if (devices.isEmpty && offline.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Text('沒有符合的 USB 裝置'),
          )
        else
          ...devices.map((device) => CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _selected.contains(device.busid),
                onChanged: _busy
                    ? null
                    : (checked) => setState(() {
                          _dirty = true;
                          if (checked == true) {
                            _selected.add(device.busid);
                          } else {
                            _selected.remove(device.busid);
                          }
                        }),
                title: Text(device.name),
                subtitle: Text('${device.busid}  ·  ${device.identity}'
                    '${device.identity.endsWith('|') ? '  ·  無序號：同型號共用規則' : ''}'),
                secondary: Tooltip(
                  message: device.bound ? '已 bind' : '未 bind',
                  child: Icon(device.bound ? Icons.link : Icons.link_off),
                ),
              )),
        if (offline.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text('已儲存但未連線', style: Theme.of(context).textTheme.titleMedium),
          ...offline.map((identity) => CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _offlineSelected.contains(identity),
                onChanged: _busy
                    ? null
                    : (checked) => setState(() {
                          _dirty = true;
                          if (checked == true) {
                            _offlineSelected.add(identity);
                          } else {
                            _offlineSelected.remove(identity);
                          }
                        }),
                title: Text(identity),
                subtitle: const Text('裝置重新插入時套用'),
                secondary: const Icon(Icons.usb_off),
              )),
        ],
      ],
    );
  }

  Widget _exportsSection(Map<String, dynamic>? status) {
    final exports = (status?['exports'] as List<dynamic>? ?? const [])
        .map((item) => item.toString())
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('目前匯出', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 10),
        if (exports.isEmpty)
          const Text('沒有匯出中的裝置')
        else
          ...exports.map((line) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Text(line),
              )),
      ],
    );
  }
}
