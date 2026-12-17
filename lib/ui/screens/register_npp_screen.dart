import 'package:material_ui/material_ui.dart';

import '../../data/repositories/pengguna_repository.dart';
import '../../data/repositories/register_npp_repository.dart';
import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/pengguna.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../../domain/utils/register_npp_csv.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../../services/register_npp_export_service.dart';
import '../theme/app_theme.dart';

/// Layar Register NPP (obat terkendali), baca-saja + ekspor CSV.
/// Hanya APJ / Apoteker Pendamping yang boleh membuka & mengekspor (RBAC).
class RegisterNppScreen extends StatefulWidget {
  const RegisterNppScreen({
    super.key,
    required this.registerNppRepository,
    required this.penggunaRepository,
    this.registerNppExporter,
    this.clock,
  });

  final RegisterNppRepository registerNppRepository;
  final PenggunaRepository penggunaRepository;
  final RegisterNppExporter? registerNppExporter;
  final DateTime Function()? clock;

  @override
  State<RegisterNppScreen> createState() => _RegisterNppScreenState();
}

class _RegisterNppScreenState extends State<RegisterNppScreen> {
  final TextEditingController _pinController = TextEditingController();

  late final RegisterNppExporter _exporter =
      widget.registerNppExporter ?? MethodChannelRegisterNppExporter();

  DateTime _now() => (widget.clock ?? DateTime.now)();

  bool _loadingUsers = true;
  String? _unlockError;
  bool _unlocking = false;
  List<Pengguna> _apoteker = const <Pengguna>[];
  String? _selectedUserId;
  Pengguna? _aktor;

  RegisterNppKategori _kategori = RegisterNppKategori.semua;
  late DateTime _dari;
  late DateTime _sampai;

  int _registerRequest = 0;
  bool _loadingRegister = false;
  String? _registerError;
  RegisterNppResult? _result;
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    final today = _now();
    _dari = DateTime(today.year, today.month, 1);
    _sampai = DateTime(today.year, today.month, today.day);
    _loadUsers();
  }

  @override
  void dispose() {
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _loadUsers() async {
    setState(() {
      _loadingUsers = true;
      _unlockError = null;
    });
    try {
      final users = await widget.penggunaRepository.listPengguna(
        hanyaAktif: true,
      );
      if (!mounted) return;
      setState(() {
        _apoteker = users
            .where((u) => u.peran.isApoteker)
            .toList(growable: false);
        _selectedUserId = _apoteker.isEmpty ? null : _apoteker.first.id;
        _loadingUsers = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _unlockError = 'Gagal memuat daftar apoteker: $e';
        _loadingUsers = false;
      });
    }
  }

  Future<void> _unlock() async {
    if (_unlocking) return;
    final userId = _selectedUserId;
    if (userId == null) {
      setState(() => _unlockError = 'Belum ada akun APJ/Apoteker aktif.');
      return;
    }
    if (_pinController.text.trim().length != 6) {
      setState(() => _unlockError = 'PIN harus 6 digit.');
      return;
    }
    setState(() {
      _unlocking = true;
      _unlockError = null;
    });
    try {
      final aktor = await widget.penggunaRepository.verifikasiPin(
        penggunaId: userId,
        pin: _pinController.text.trim(),
      );
      final cek = RbacEvaluator.check(
        aktor: aktor,
        aksi: AksiRbac.registerNpp,
      );
      if (!cek.allowed) {
        if (!mounted) return;
        setState(() {
          _unlocking = false;
          _unlockError = cek.reason ?? 'Peran tidak berwenang membuka register.';
        });
        return;
      }
      if (!mounted) return;
      setState(() {
        _aktor = aktor;
        _unlocking = false;
        _pinController.clear();
      });
      await _loadRegister();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _unlocking = false;
        _unlockError = e.toString();
      });
    }
  }

  Future<void> _loadRegister() async {
    if (_aktor == null) return;
    final request = ++_registerRequest;
    setState(() {
      _loadingRegister = true;
      _registerError = null;
    });
    try {
      final result = await widget.registerNppRepository.muatRegister(
        kategori: _kategori,
        dari: _dari,
        sampai: _sampai,
      );
      if (!mounted || request != _registerRequest) return;
      setState(() {
        _result = result;
        _loadingRegister = false;
      });
    } catch (e) {
      if (!mounted || request != _registerRequest) return;
      setState(() {
        _registerError = e.toString();
        _loadingRegister = false;
      });
    }
  }

  Future<void> _pilihTanggal({required bool awal}) async {
    final current = awal ? _dari : _sampai;
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (awal) {
        _dari = picked;
        if (_dari.isAfter(_sampai)) _sampai = picked;
      } else {
        _sampai = picked;
        if (_sampai.isBefore(_dari)) _dari = picked;
      }
    });
    await _loadRegister();
  }

  Future<void> _export() async {
    final aktor = _aktor;
    final result = _result;
    if (aktor == null) return;
    final cek = RbacEvaluator.check(aktor: aktor, aksi: AksiRbac.registerNpp);
    if (!cek.allowed) {
      _showSnack(cek.reason ?? 'Peran tidak berwenang mengekspor register.');
      return;
    }
    setState(() => _exporting = true);
    try {
      final csv = buildRegisterNppCsv(result ?? _emptyResult());
      final fileName = 'register-npp-${_kategori.dbValue}-'
          '${result?.dari ?? formatIsoDate(_dari)}_'
          '${result?.sampai ?? formatIsoDate(_sampai)}.csv';
      final saved = await _exporter.saveCsv(fileName: fileName, csv: csv);
      if (!mounted) return;
      _showSnack(
        saved == null
            ? 'Ekspor dibatalkan.'
            : 'CSV Register NPP tersimpan: $saved',
      );
    } catch (e) {
      if (!mounted) return;
      _showSnack('Gagal mengekspor CSV: $e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  RegisterNppResult _emptyResult() {
    return RegisterNppResult(
      rows: const <RegisterNppRow>[],
      saldoAwal: 0,
      saldoAkhir: 0,
      saldoAwalAktif: 0,
      saldoAwalKarantina: 0,
      saldoAkhirAktif: 0,
      saldoAkhirKarantina: 0,
      dari: formatIsoDate(_dari),
      sampai: formatIsoDate(_sampai),
      kategori: _kategori,
    );
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Register NPP'),
        actions: <Widget>[
          if (_aktor != null)
            IconButton(
              tooltip: 'Muat Ulang',
              onPressed: _loadingRegister ? null : _loadRegister,
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: _aktor == null ? _buildLock() : _buildRegister(),
    );
  }

  Widget _buildLock() {
    if (_loadingUsers) {
      return const Center(child: CircularProgressIndicator());
    }
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const Icon(
                    Icons.lock_outline,
                    size: 40,
                    color: AppTheme.brandBlue,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Register Obat Terkendali (NPP)',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Hanya APJ / Apoteker Pendamping yang boleh membuka dan '
                    'mengekspor register. Pilih akun dan masukkan PIN 6 digit.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_apoteker.isEmpty) ...<Widget>[
                    if (_unlockError == null)
                      const Text(
                        'Belum ada akun APJ/Apoteker Pendamping aktif. '
                        'Tambahkan pengguna di menu Shift & Pengguna.',
                        style: TextStyle(color: AppTheme.textSecondary),
                      ),
                    OutlinedButton(
                      onPressed: _loadUsers,
                      child: const Text('Muat Ulang Daftar Apoteker'),
                    ),
                  ] else ...<Widget>[
                    DropdownButtonFormField<String>(
                      initialValue: _selectedUserId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Akun apoteker',
                      ),
                      items: _apoteker
                          .map(
                            (u) => DropdownMenuItem<String>(
                              value: u.id,
                              child: Text('${u.nama} - ${u.peran.label}'),
                            ),
                          )
                          .toList(growable: false),
                      onChanged: _unlocking
                          ? null
                          : (v) => setState(() => _selectedUserId = v),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _pinController,
                      obscureText: true,
                      maxLength: 6,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'PIN',
                        counterText: '',
                      ),
                      onSubmitted: (_) => _unlock(),
                    ),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: _unlocking ? null : _unlock,
                      icon: const Icon(Icons.lock_open),
                      label: Text(_unlocking ? 'Memeriksa...' : 'Buka Register'),
                    ),
                  ],
                  if (_unlockError != null) ...<Widget>[
                    const SizedBox(height: 12),
                    Text(
                      _unlockError!,
                      style: const TextStyle(
                        color: AppTheme.dangerRed,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRegister() {
    final result = _result;
    return RefreshIndicator(
      onRefresh: _loadRegister,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: <Widget>[
          _buildFilterCard(),
          const SizedBox(height: 12),
          if (!_loadingRegister && _registerError == null && result != null)
            _buildSummary(result),
          const SizedBox(height: 12),
          if (_loadingRegister)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_registerError != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      _registerError!,
                      style: const TextStyle(color: AppTheme.dangerRed),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _loadRegister,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Coba Lagi'),
                    ),
                  ],
                ),
              ),
            )
          else if (result == null || result.rows.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      'Tidak ada mutasi NPP pada periode ini.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Ubah golongan atau rentang tanggal untuk melihat '
                      'periode lain.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            ...result.rows.map(_buildRowCard),
        ],
      ),
    );
  }

  Widget _buildFilterCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            DropdownButtonFormField<RegisterNppKategori>(
              initialValue: _kategori,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Golongan'),
              items: RegisterNppKategori.values
                  .map(
                    (k) => DropdownMenuItem<RegisterNppKategori>(
                      value: k,
                      child: Text(k.label),
                    ),
                  )
                  .toList(growable: false),
              onChanged: (v) {
                if (v == null) return;
                setState(() => _kategori = v);
                _loadRegister();
              },
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => _pilihTanggal(awal: true),
              icon: const Icon(Icons.event, size: 18),
              label: Text('Dari ${formatTanggalId(formatIsoDate(_dari))}'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _pilihTanggal(awal: false),
              icon: const Icon(Icons.event_available, size: 18),
              label: Text('Sampai ${formatTanggalId(formatIsoDate(_sampai))}'),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _exporting ? null : _export,
                icon: const Icon(Icons.download),
                label: Text(_exporting ? 'Menyiapkan CSV...' : 'Ekspor CSV'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummary(RegisterNppResult result) {
    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: _SaldoCard(
                title: 'Saldo Aktif',
                value: result.saldoAkhirAktif,
                color: AppTheme.brandBlue,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _SaldoCard(
                title: 'Karantina',
                value: result.saldoAkhirKarantina,
                color: const Color(0xFFB45309),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _SaldoCard(
                title: 'Total',
                value: result.saldoAkhir,
                color: const Color(0xFF0F766E),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            'Saldo awal periode: aktif ${result.saldoAwalAktif}, '
            'karantina ${result.saldoAwalKarantina}, '
            'total ${result.saldoAwal}',
            style: const TextStyle(
              fontSize: 12.5,
              color: AppTheme.textSecondary,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRowCard(RegisterNppRow row) {
    final arahColor = row.isPindahLokasiStok
        ? const Color(0xFFB45309)
        : (row.masuk ? const Color(0xFF0F766E) : AppTheme.dangerRed);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      row.namaObat,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: arahColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      row.labelJumlah,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: arahColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                <String>[
                  row.jenisMutasiLabel,
                  row.golonganLabel,
                  if (row.sediaanKekuatan.isNotEmpty) row.sediaanKekuatan,
                ].join(' | '),
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: <Widget>[
                  _kv('Batch', row.nomorBatch),
                  _kv('ED', formatTanggalId(row.tanggalEd)),
                  _kv('Tanggal', formatTanggalId(row.tanggalMutasi)),
                  _kv('Aktif', '${row.saldoAktifSetelah}'),
                  _kv('Karantina', '${row.saldoKarantinaSetelah}'),
                  _kv('Total', '${row.saldoSetelah}'),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: <Widget>[
                  if (row.nomorDokumen != null)
                    _kv('Dokumen', row.nomorDokumen!),
                  if (row.nomorResep != null) _kv('Resep', row.nomorResep!),
                  if (row.pasien != null) _kv('Pasien', row.pasien!),
                  if (row.tujuanPenyerahan != null &&
                      row.tujuanPenyerahan != row.pasien)
                    _kv('Tujuan/Sumber', row.tujuanPenyerahan!),
                  _kv('Petugas', row.petugas),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _kv(String label, String value) {
    return RichText(
      text: TextSpan(
        style: const TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
        children: <TextSpan>[
          TextSpan(text: '$label: '),
          TextSpan(
            text: value,
            style: const TextStyle(
              color: AppTheme.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _SaldoCard extends StatelessWidget {
  const _SaldoCard({
    required this.title,
    required this.value,
    required this.color,
  });

  final String title;
  final int value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              '$value',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
