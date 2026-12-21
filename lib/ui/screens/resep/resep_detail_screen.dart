import 'konfirmasi_rsp.dart';
import 'konfirmasi_identitas.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/obat_repository.dart';
import '../../../data/repositories/pengaturan_repository.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../data/repositories/resep_repository.dart';
import '../../../data/repositories/shift_repository.dart';
import '../../../data/repositories/stok_repository.dart';
import '../../../domain/enums/fase4_enums.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/models/pengaturan_apotek.dart';
import '../../../domain/models/pengguna.dart';
import '../../../domain/models/resep.dart';
import '../../../domain/utils/bud_calculator.dart';
import '../../../domain/utils/etiket_and_docs_pdf_layout.dart';
import '../../../domain/utils/rupiah.dart';
import '../../../domain/utils/tanggal_ed_parser.dart';
import '../../../services/document_printer_service.dart';
import '../../../services/thermal_printer_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/farmasi_badges.dart';

class ResepDetailScreen extends StatefulWidget {
  const ResepDetailScreen({
    super.key,
    required this.resepId,
    required this.resepRepository,
    required this.obatRepository,
    required this.stokRepository,
    required this.penggunaRepository,
    required this.pengaturanRepository,
    this.shiftRepository,
    this.thermalPrinterService,
    this.documentPrinterService,
    this.clock,
    this.onSerahkanKeKasir,
  });

  final String resepId;
  final ResepRepository resepRepository;
  final ObatRepository obatRepository;
  final StokRepository stokRepository;
  final PenggunaRepository penggunaRepository;
  final PengaturanRepository pengaturanRepository;
  final ShiftRepository? shiftRepository;
  final ThermalPrinterService? thermalPrinterService;
  final DocumentPrinterService? documentPrinterService;
  final DateTime Function()? clock;
  final void Function(ResepDetail detail)? onSerahkanKeKasir;

  @override
  State<ResepDetailScreen> createState() => _ResepDetailScreenState();
}

class _ResepDetailScreenState extends State<ResepDetailScreen> {
  final _catAdminCtrl = TextEditingController();
  final _catFarmCtrl = TextEditingController();
  final _catKlinCtrl = TextEditingController();

  bool _loading = true;
  bool _submitting = false;
  bool _mutated = false;
  String? _error;
  String? _bannerMessage;
  bool _bannerWarning = false;

  bool _perluRsp = true;
  String? _alasanTahan;
  String? _konflikRsp;
  ResepDetail? _detail;
  PengaturanApotek? _pengaturan;
  List<Pengguna> _allActiveUsers = const <Pengguna>[];
  Pengguna? _activeShiftUser;

  StatusSkrining _skrAdmin = StatusSkrining.belum;
  StatusSkrining _skrFarm = StatusSkrining.belum;
  StatusSkrining _skrKlin = StatusSkrining.belum;
  String? _selectedApotekerId;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  List<Pengguna> get _licensedApotekerList {
    final today = _now();
    return _allActiveUsers
        .where((u) => u.peran.isApoteker && u.hasValidSipaOn(today))
        .toList();
  }

  List<Pengguna> get _apjList =>
      _allActiveUsers.where((u) => u.peran == PeranPengguna.apj).toList();

  List<Pengguna> get _kefarmasianList =>
      _allActiveUsers.where((u) => u.peran.isTenagaKefarmasian).toList();

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _catAdminCtrl.dispose();
    _catFarmCtrl.dispose();
    _catKlinCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await widget.resepRepository.getResepDetail(widget.resepId);
      final cfg = await widget.pengaturanRepository.getPengaturan();
      final users = await widget.penggunaRepository.listPengguna(
        hanyaAktif: true,
      );
      Pengguna? shiftUser;
      final shiftRepo = widget.shiftRepository;
      if (shiftRepo != null) {
        final shift = await shiftRepo.getShiftAktif();
        if (shift != null) {
          shiftUser = await widget.penggunaRepository.getPenggunaById(
            shift.penggunaId,
          );
        }
      }
      final tahan = d == null ? null : await widget.resepRepository.alasanTahan(d.resep);
      final konflik = d == null ? null : await widget.resepRepository.konflikRsp(d.resep);
      final perluRsp = d != null && d.resep.status != StatusResep.diserahkan &&
          d.resep.status != StatusResep.dibatalkan &&
          !await widget.resepRepository.sudahDicatat(d.resep);
      if (!mounted) return;
      if (d != null) {
        _skrAdmin = d.resep.skriningAdministratif;
        _skrFarm = d.resep.skriningFarmasetik;
        _skrKlin = d.resep.skriningKlinis;
        _catAdminCtrl.text = d.resep.catatanAdministratif ?? '';
        _catFarmCtrl.text = d.resep.catatanFarmasetik ?? '';
        _catKlinCtrl.text = d.resep.catatanKlinis ?? '';
      }
      final today = _now();
      final apotekers = users
          .where((u) => u.peran.isApoteker && u.hasValidSipaOn(today))
          .toList();
      setState(() {
        _perluRsp = perluRsp;
        _alasanTahan = tahan;
        _konflikRsp = konflik;
        _detail = d;
        _pengaturan = cfg;
        _allActiveUsers = users;
        _activeShiftUser = shiftUser;
        if (_selectedApotekerId == null ||
            !apotekers.any((u) => u.id == _selectedApotekerId)) {
          _selectedApotekerId = apotekers.isNotEmpty
              ? apotekers.first.id
              : null;
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat detail resep: $e';
        _loading = false;
      });
    }
  }

  Future<({String alasan, String pin})?> _konfirmasiBatal(String nama) {
    var alasan = '';
    var pin = '';
    return showDialog<({String alasan, String pin})>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Batalkan resep?'),
        content: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${_detail!.resep.nomorResep} • $nama'),
            const Text('Periksa resep asli dan riwayat pengambilan. Pembatalan bersifat final. '
                'Bahan racikan yang terpakai tidak kembali ke stok.'),
            TextField(key: const Key('alasan-batal-resep'),
                decoration: const InputDecoration(labelText: 'Alasan pembatalan'),
                onChanged: (v) => alasan = v),
            TextField(key: const Key('pin-batal-resep'), obscureText: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'PIN apoteker'),
                onChanged: (v) => pin = v),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Kembali')),
          FilledButton(key: const Key('konfirmasi-batal-resep'),
              onPressed: () => Navigator.pop(ctx, (alasan: alasan, pin: pin)),
              child: const Text('Ya, batalkan')),
        ],
      ),
    );
  }

  Future<void> _simpanSkrining(StatusResep statusTujuan) async {
    if (_submitting) return;
    final apotekerId = _selectedApotekerId;
    if (apotekerId == null || apotekerId.isEmpty) {
      setState(() {
        _bannerWarning = true;
        _bannerMessage =
            'Ditolak: belum ada APJ atau Apoteker Pendamping ber-SIPA aktif. Tambah Apoteker di tab Shift & Pengguna terlebih dahulu.';
      });
      return;
    }
    setState(() {
      _submitting = true;
      _bannerMessage = null;
    });
    try {
      final versi = _detail!.versiDiperiksa;
      final batal = statusTujuan == StatusResep.dibatalkan;
      final keputusan = batal
          ? await _konfirmasiBatal(_licensedApotekerList.firstWhere((u) => u.id == apotekerId).nama)
          : null;
      if (!mounted || (batal && keputusan == null)) return;
      await widget.resepRepository.simpanSkriningResep(
        resepId: widget.resepId,
        versiDiperiksa: versi,
        alasanBatal: keputusan?.alasan,
        pinBatal: keputusan?.pin,
        administratif: _skrAdmin,
        farmasetik: _skrFarm,
        klinis: _skrKlin,
        catatanAdministratif: _catAdminCtrl.text,
        catatanFarmasetik: _catFarmCtrl.text,
        catatanKlinis: _catKlinCtrl.text,
        statusTujuan: statusTujuan,
        apotekerId: apotekerId,
      );
      _mutated = true;
      if (!mounted) return;
      await _loadData();
      if (!mounted) return;
      setState(() {
        _bannerWarning = false;
        _bannerMessage = statusTujuan == StatusResep.terskrin
            ? 'Skrining 3 aspek selesai. Status resep diperbarui menjadi Terskrin.'
            : 'Status resep diperbarui menjadi ${statusTujuan.label}.';
      });
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _bannerWarning = true;
        _bannerMessage = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _bannerWarning = true;
        _bannerMessage = 'Gagal menyimpan skrining resep: $e';
      });
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _openKomunikasiDialog() async {
    final apotekers = _licensedApotekerList;
    if (apotekers.isEmpty) {
      setState(() {
        _bannerWarning = true;
        _bannerMessage =
            'Belum ada Apoteker ber-SIPA aktif untuk mencatat log komunikasi dokter.';
      });
      return;
    }
    var kanal = KanalKomunikasiDokter.telepon;
    var apotekerId = _selectedApotekerId ?? apotekers.first.id;
    final lawanCtrl = TextEditingController(
      text: _detail?.resep.namaDokter ?? '',
    );
    final hasilCtrl = TextEditingController();
    String? dlgErr;
    var isSubmitting = false;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: () {
          lawanCtrl.dispose();
          hasilCtrl.dispose();
        },
        child: StatefulBuilder(
          builder: (ctx, setDlgState) => PopScope<Object?>(
            canPop: !isSubmitting,
            child: AlertDialog(
              title: const Text('Log Komunikasi Dokter'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (dlgErr != null) ...<Widget>[
                      InfoBannerBox(isWarning: true, text: dlgErr!),
                      const SizedBox(height: 8),
                    ],
                    DropdownButtonFormField<String>(
                      key: ValueKey<String>(apotekerId),
                      initialValue: apotekerId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Apoteker *',
                      ),
                      items: apotekers
                          .map(
                            (u) => DropdownMenuItem<String>(
                              value: u.id,
                              child: Text(u.nama),
                            ),
                          )
                          .toList(),
                      onChanged: isSubmitting
                          ? null
                          : (v) {
                              if (v != null) setDlgState(() => apotekerId = v);
                            },
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<KanalKomunikasiDokter>(
                      key: ValueKey<KanalKomunikasiDokter>(kanal),
                      initialValue: kanal,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Kanal Komunikasi *',
                      ),
                      items: KanalKomunikasiDokter.values
                          .map(
                            (k) => DropdownMenuItem<KanalKomunikasiDokter>(
                              value: k,
                              child: Text(k.label),
                            ),
                          )
                          .toList(),
                      onChanged: isSubmitting
                          ? null
                          : (v) {
                              if (v != null) setDlgState(() => kanal = v);
                            },
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      key: const Key('komunikasi_lawan_field'),
                      controller: lawanCtrl,
                      enabled: !isSubmitting,
                      decoration: const InputDecoration(
                        labelText: 'Lawan Bicara (Dokter / Klinik) *',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      key: const Key('komunikasi_hasil_field'),
                      controller: hasilCtrl,
                      enabled: !isSubmitting,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Hasil Konfirmasi Dokter *',
                      ),
                    ),
                  ],
                ),
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: isSubmitting
                      ? null
                      : () => Navigator.of(ctx).pop(false),
                  child: const Text('Batal'),
                ),
                ElevatedButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          final lawan = lawanCtrl.text;
                          final hasil = hasilCtrl.text;
                          setDlgState(() {
                            isSubmitting = true;
                            dlgErr = null;
                          });
                          try {
                            await widget.resepRepository.catatKomunikasiDokter(
                              resepId: widget.resepId,
                              kanal: kanal,
                              lawanBicara: lawan,
                              hasil: hasil,
                              apotekerId: apotekerId,
                            );
                            if (ctx.mounted) Navigator.of(ctx).pop(true);
                          } on DomainValidationException catch (e) {
                            if (ctx.mounted) {
                              setDlgState(() {
                                dlgErr = e.message;
                                isSubmitting = false;
                              });
                            }
                          } catch (e) {
                            if (ctx.mounted) {
                              setDlgState(() {
                                dlgErr = 'Gagal mencatat komunikasi: $e';
                                isSubmitting = false;
                              });
                            }
                          }
                        },
                  child: Text(isSubmitting ? 'Menyimpan...' : 'Simpan Log'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (saved == true) {
      _mutated = true;
      await _loadData();
    }
  }

  Future<void> _openPeracikanDialog(ResepItemDetail itemDetail) async {
    final versiRacik = _detail!.versiDiperiksa;
    final actors = _kefarmasianList;
    if (actors.isEmpty) {
      setState(() {
        _bannerWarning = true;
        _bannerMessage =
            'Belum ada Tenaga Kefarmasian aktif (APJ/Apoteker Pendamping/TTK) untuk mencatat peracikan.';
      });
      return;
    }

    var bentuk = BentukRacikan.puyer;
    SubtipeCairanRacikan? subtipe;
    var isObatLuar = false;
    var edukasiHabiskan = false;
    var aktorId = actors.first.id;
    final jumlahCtrl = TextEditingController(text: '10');
    final satuanCtrl = TextEditingController(text: 'bungkus');
    final bobotCtrl = TextEditingController(text: '500');
    final aturanCtrl = TextEditingController(
      text: itemDetail.item.aturanPakai ?? itemDetail.item.signa ?? '',
    );
    final batasProdCtrl = TextEditingController();
    final caraSimpanCtrl = TextEditingController();
    String? dlgErr;
    var isSubmitting = false;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: () {
          jumlahCtrl.dispose();
          satuanCtrl.dispose();
          bobotCtrl.dispose();
          aturanCtrl.dispose();
          batasProdCtrl.dispose();
          caraSimpanCtrl.dispose();
        },
        child: StatefulBuilder(
          builder: (ctx, setDlgState) {
            BudCalculationResult? preview;
            String? previewErr;
            try {
              final batasProd = int.tryParse(batasProdCtrl.text.trim());
              preview = BudCalculator.hitung(
                bentuk: bentuk,
                subtipeCairan: bentuk.isCair ? subtipe : null,
                tanggalRacik: _now(),
                batasProduksiAwalHari: batasProd != null && batasProd > 0
                    ? batasProd
                    : null,
                isObatLuarAtauSuntik: isObatLuar,
              );
            } on DomainValidationException catch (e) {
              previewErr = e.message;
            }
            return PopScope<Object?>(
              canPop: !isSubmitting,
              child: AlertDialog(
                title: Text('Peracikan - ${itemDetail.namaObat}'),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      if (dlgErr != null) ...<Widget>[
                        InfoBannerBox(isWarning: true, text: dlgErr!),
                        const SizedBox(height: 8),
                      ],
                      DropdownButtonFormField<String>(
                        key: ValueKey<String>(aktorId),
                        initialValue: aktorId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Petugas Peracik *',
                        ),
                        items: actors
                            .map(
                              (u) => DropdownMenuItem<String>(
                                value: u.id,
                                child: Text('${u.nama} (${u.peran.label})'),
                              ),
                            )
                            .toList(),
                        onChanged: isSubmitting
                            ? null
                            : (v) {
                                if (v != null) setDlgState(() => aktorId = v);
                              },
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<BentukRacikan>(
                        key: ValueKey<BentukRacikan>(bentuk),
                        initialValue: bentuk,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Bentuk Sediaan *',
                        ),
                        items: BentukRacikan.values
                            .map(
                              (b) => DropdownMenuItem<BentukRacikan>(
                                value: b,
                                child: Text(b.label),
                              ),
                            )
                            .toList(),
                        onChanged: isSubmitting
                            ? null
                            : (v) {
                                if (v == null) return;
                                setDlgState(() {
                                  bentuk = v;
                                  isObatLuar = v.isTopikalDefault;
                                  if (v.isCair && subtipe == null) {
                                    subtipe =
                                        SubtipeCairanRacikan.airTanpaPengawet;
                                  }
                                });
                              },
                      ),
                      if (bentuk.isCair) ...<Widget>[
                        const SizedBox(height: 8),
                        DropdownButtonFormField<SubtipeCairanRacikan>(
                          key: ValueKey<SubtipeCairanRacikan?>(subtipe),
                          initialValue:
                              subtipe ?? SubtipeCairanRacikan.airTanpaPengawet,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Subtipe Sediaan Cair *',
                          ),
                          items: SubtipeCairanRacikan.values
                              .map(
                                (s) => DropdownMenuItem<SubtipeCairanRacikan>(
                                  value: s,
                                  child: Text(s.label),
                                ),
                              )
                              .toList(),
                          onChanged: isSubmitting
                              ? null
                              : (v) => setDlgState(() => subtipe = v),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: TextField(
                              key: const Key('racikan_jumlah_field'),
                              controller: jumlahCtrl,
                              enabled: !isSubmitting,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Jumlah Sediaan *',
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: satuanCtrl,
                              enabled: !isSubmitting,
                              decoration: const InputDecoration(
                                labelText: 'Satuan *',
                                hintText: 'bungkus/kapsul/pot',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: TextField(
                              controller: bobotCtrl,
                              enabled: !isSubmitting,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Bobot/sediaan (mg)',
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: batasProdCtrl,
                              enabled: !isSubmitting,
                              keyboardType: TextInputType.number,
                              onChanged: (_) => setDlgState(() {}),
                              decoration: const InputDecoration(
                                labelText: 'Batas Produksi (hr)',
                                hintText: 'Misal 1 / 7',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        key: const Key('racikan_aturan_field'),
                        controller: aturanCtrl,
                        enabled: !isSubmitting,
                        decoration: const InputDecoration(
                          labelText: 'Aturan Pakai Etiket *',
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: caraSimpanCtrl,
                        enabled: !isSubmitting,
                        decoration: InputDecoration(
                          labelText: 'Cara Simpan (kosongkan = default)',
                          hintText: preview?.caraSimpanDefault,
                        ),
                      ),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: isObatLuar,
                        onChanged: isSubmitting
                            ? null
                            : (v) => setDlgState(() => isObatLuar = v ?? false),
                        title: const Text(
                          'Obat luar / suntik (Etiket Biru)',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: edukasiHabiskan,
                        onChanged: isSubmitting
                            ? null
                            : (v) => setDlgState(
                                () => edukasiHabiskan = v ?? false,
                              ),
                        title: const Text(
                          'Tambahkan edukasi "Habiskan" (opsional, bukan syarat wajib)',
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (previewErr != null)
                        InfoBannerBox(
                          isWarning: true,
                          icon: Icons.block,
                          text: previewErr,
                        )
                      else if (preview != null)
                        InfoBannerBox(
                          icon: Icons.schedule_outlined,
                          text:
                              'Pratinjau BUD: ${preview.budTanggalIso} (${preview.budHari} hari)\n'
                              'Dasar: ${preview.dasarBud}\n'
                              'Etiket: ${preview.warnaEtiketOtomatis.label}'
                              '${preview.kocokDahuluOtomatis ? ' | KOCOK DAHULU' : ''}',
                        ),
                    ],
                  ),
                ),
                actions: <Widget>[
                  TextButton(
                    onPressed: isSubmitting
                        ? null
                        : () => Navigator.of(ctx).pop(false),
                    child: const Text('Batal'),
                  ),
                  ElevatedButton(
                    key: const Key('racikan_simpan_btn'),
                    onPressed: isSubmitting
                        ? null
                        : () async {
                            if (isSubmitting) return;
                            final jumlah =
                                int.tryParse(jumlahCtrl.text.trim()) ?? 0;
                            final satuan = satuanCtrl.text;
                            final bobot = int.tryParse(bobotCtrl.text.trim());
                            final aturan = aturanCtrl.text;
                            final batasProd = int.tryParse(
                              batasProdCtrl.text.trim(),
                            );
                            final caraSimpan = caraSimpanCtrl.text;
                            setDlgState(() {
                              isSubmitting = true;
                              dlgErr = null;
                            });
                            try {
                              await widget.resepRepository.catatPeracikan(
                                versiDiperiksa: versiRacik,
                                resepId: widget.resepId,
                                resepItemId: itemDetail.item.id,
                                bentuk: bentuk,
                                subtipeCairan: bentuk.isCair ? subtipe : null,
                                isObatLuarAtauSuntik: isObatLuar,
                                jumlahSediaan: jumlah,
                                satuanSediaan: satuan,
                                bobotPerSediaanMg: bobot,
                                aturanPakai: aturan,
                                batasProduksiAwalHari: batasProd,
                                caraSimpanOverride: caraSimpan,
                                edukasiHabiskan: edukasiHabiskan,
                                aktorId: aktorId,
                              );
                              if (ctx.mounted) Navigator.of(ctx).pop(true);
                            } on DomainValidationException catch (e) {
                              if (ctx.mounted) {
                                setDlgState(() {
                                  dlgErr = e.message;
                                  isSubmitting = false;
                                });
                              }
                            } on InsufficientStockException catch (e) {
                              if (ctx.mounted) {
                                setDlgState(() {
                                  dlgErr = e.message;
                                  isSubmitting = false;
                                });
                              }
                            } catch (e) {
                              if (ctx.mounted) {
                                setDlgState(() {
                                  dlgErr = 'Gagal menyimpan peracikan: $e';
                                  isSubmitting = false;
                                });
                              }
                            }
                          },
                    child: Text(
                      isSubmitting ? 'Meracik...' : 'Simpan Peracikan',
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
    if (!mounted) return;
    if (saved == true) {
      _mutated = true;
      await _loadData();
    }
  }

  Future<void> _openEtiketPreview(
    ResepItemDetail itemDetail,
    Racikan racikan,
  ) async {
    final detail = _detail;
    final pengaturan = _pengaturan;
    if (detail == null || pengaturan == null) return;
    final etiket = EtiketData(
      namaPasien: detail.resep.namaPasien,
      nomorResep: detail.resep.nomorResep,
      tanggalRacik: racikan.waktuPeracik.substring(0, 10),
      namaSediaan: '${itemDetail.namaObat} (${racikan.bentuk.label})',
      aturanPakai: racikan.aturanPakai,
      budTanggal: racikan.budTanggal,
      budHari: racikan.budHari,
      caraSimpan: racikan.caraSimpan,
      warnaEtiket: racikan.warnaEtiket,
      kocokDahulu: racikan.kocokDahulu,
      edukasiHabiskan: racikan.edukasiHabiskan,
      jumlahLabel: '${racikan.jumlahSediaan} ${racikan.satuanSediaan}',
    );
    final lines = EtiketAndDocsPdfLayout.etiketPdfLines(
      etiket: etiket,
      pengaturan: pengaturan,
    );
    final bgColor = racikan.warnaEtiket == WarnaEtiket.biru
        ? const Color(0xFFDBEAFE)
        : Colors.white;
    final borderColor = racikan.warnaEtiket == WarnaEtiket.biru
        ? const Color(0xFF2563EB)
        : AppTheme.borderSubtle;

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Pratinjau Etiket (${racikan.warnaEtiket.label})'),
        content: SingleChildScrollView(
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: borderColor, width: 1.5),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: lines.map((l) {
                if (l.divider) {
                  return const Divider(height: 10);
                }
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 1.5),
                  child: Text(
                    l.text,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: l.bold ? FontWeight.w700 : FontWeight.w400,
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Tutup'),
          ),
          OutlinedButton.icon(
            onPressed: () async {
              try {
                final svc =
                    widget.documentPrinterService ??
                    MethodChannelDocumentPrinterService();
                final status = await svc.printDocument(
                  jobName: 'Etiket ${detail.resep.nomorResep}',
                  pageWidthMm: 80,
                  pageHeightMm: 100,
                  lines: lines,
                );
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(status == 'dialog_dibuka'
                          ? 'Dialog cetak PDF etiket dibuka.'
                          : 'PDF $status'),
                    ),
                  );
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Gagal cetak PDF etiket: $e')),
                  );
                }
              }
            },
            icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
            label: const Text('PDF'),
          ),
          ElevatedButton.icon(
            onPressed: () async {
              final mac = (pengaturan.printerMacAddress ?? '').trim();
              if (mac.isEmpty) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Printer Bluetooth belum dipilih di Pengaturan.',
                      ),
                    ),
                  );
                }
                return;
              }
              try {
                final bytes = EtiketAndDocsPdfLayout.encodeEtiketEscPos(
                  etiket: etiket,
                  pengaturan: pengaturan,
                );
                final svc =
                    widget.thermalPrinterService ??
                    MethodChannelThermalPrinterService();
                await svc.printBytes(address: mac, bytes: bytes);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Etiket dikirim ke printer Bluetooth.'),
                    ),
                  );
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Gagal cetak Bluetooth etiket: $e')),
                  );
                }
              }
            },
            icon: const Icon(Icons.bluetooth, size: 18),
            label: const Text('Bluetooth'),
          ),
        ],
      ),
    );
  }

  Future<void> _openSalinanResepDialog() async {
    final apjs = _apjList;
    if (apjs.isEmpty) {
      setState(() {
        _bannerWarning = true;
        _bannerMessage =
            'Pembuatan Salinan Resep / Iter hanya berwenang dilakukan oleh APJ. Tambahkan akun APJ di tab Shift & Pengguna.';
      });
      return;
    }
    var jenis = JenisSalinanResep.salinan;
    var statusSerah = StatusPenyerahanSalinan.det;
    var apjId = apjs.first.id;
    final iterCtrl = TextEditingController(text: '0');
    final catCtrl = TextEditingController();
    String? dlgErr;
    var isSubmitting = false;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: () {
          iterCtrl.dispose();
          catCtrl.dispose();
        },
        child: StatefulBuilder(
          builder: (ctx, setDlgState) => PopScope<Object?>(
            canPop: !isSubmitting,
            child: AlertDialog(
              title: const Text('Buat Salinan Resep / Iter (APJ)'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (dlgErr != null) ...<Widget>[
                      InfoBannerBox(isWarning: true, text: dlgErr!),
                      const SizedBox(height: 8),
                    ],
                    DropdownButtonFormField<String>(
                      key: ValueKey<String>(apjId),
                      initialValue: apjId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'APJ Penandatangan *',
                      ),
                      items: apjs
                          .map(
                            (u) => DropdownMenuItem<String>(
                              value: u.id,
                              child: Text(u.nama),
                            ),
                          )
                          .toList(),
                      onChanged: isSubmitting
                          ? null
                          : (v) {
                              if (v != null) setDlgState(() => apjId = v);
                            },
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<JenisSalinanResep>(
                      key: ValueKey<JenisSalinanResep>(jenis),
                      initialValue: jenis,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Jenis *'),
                      items: JenisSalinanResep.values
                          .map(
                            (j) => DropdownMenuItem<JenisSalinanResep>(
                              value: j,
                              child: Text(j.label),
                            ),
                          )
                          .toList(),
                      onChanged: isSubmitting
                          ? null
                          : (v) {
                              if (v != null) setDlgState(() => jenis = v);
                            },
                    ),
                    if (jenis == JenisSalinanResep.iter) ...<Widget>[
                      const SizedBox(height: 8),
                      TextField(
                        controller: iterCtrl,
                        enabled: !isSubmitting,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Iter Ke- (1 penyerahan per waktu) *',
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    DropdownButtonFormField<StatusPenyerahanSalinan>(
                      key: ValueKey<StatusPenyerahanSalinan>(statusSerah),
                      initialValue: statusSerah,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Status Penyerahan *',
                      ),
                      items: StatusPenyerahanSalinan.values
                          .map(
                            (s) => DropdownMenuItem<StatusPenyerahanSalinan>(
                              value: s,
                              child: Text(s.label),
                            ),
                          )
                          .toList(),
                      onChanged: isSubmitting
                          ? null
                          : (v) {
                              if (v != null) setDlgState(() => statusSerah = v);
                            },
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: catCtrl,
                      enabled: !isSubmitting,
                      decoration: const InputDecoration(
                        labelText: 'Catatan Salinan (Opsional)',
                      ),
                    ),
                  ],
                ),
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: isSubmitting
                      ? null
                      : () => Navigator.of(ctx).pop(false),
                  child: const Text('Batal'),
                ),
                ElevatedButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          final iterKe = jenis == JenisSalinanResep.iter
                              ? (int.tryParse(iterCtrl.text.trim()) ?? 0)
                              : 0;
                          final catatan = catCtrl.text;
                          setDlgState(() {
                            isSubmitting = true;
                            dlgErr = null;
                          });
                          try {
                            await widget.resepRepository.buatSalinanResep(
                              resepId: widget.resepId,
                              jenis: jenis,
                              iterKe: iterKe,
                              statusPenyerahan: statusSerah,
                              apotekerId: apjId,
                              catatan: catatan,
                            );
                            if (ctx.mounted) Navigator.of(ctx).pop(true);
                          } on DomainValidationException catch (e) {
                            if (ctx.mounted) {
                              setDlgState(() {
                                dlgErr = e.message;
                                isSubmitting = false;
                              });
                            }
                          } catch (e) {
                            if (ctx.mounted) {
                              setDlgState(() {
                                dlgErr = 'Gagal membuat salinan resep: $e';
                                isSubmitting = false;
                              });
                            }
                          }
                        },
                  child: Text(isSubmitting ? 'Menyimpan...' : 'Buat Salinan'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (saved == true) {
      _mutated = true;
      await _loadData();
    }
  }

  Future<void> _printSalinanA4(SalinanResep salinan) async {
    final detail = _detail;
    final pengaturan = _pengaturan;
    if (detail == null || pengaturan == null) return;
    final pembuat = await widget.penggunaRepository.getPenggunaById(
      salinan.apotekerId,
    );
    final lines = EtiketAndDocsPdfLayout.salinanResepA4Lines(
      detail: detail,
      salinan: salinan,
      pengaturan: pengaturan,
      namaApotekerPembuat: pembuat?.nama ?? pengaturan.namaApoteker ?? '-',
      sipaApotekerPembuat: pembuat?.nomorSipa ?? pengaturan.nomorSipa,
    );
    try {
      final svc =
          widget.documentPrinterService ??
          MethodChannelDocumentPrinterService();
      final status = await svc.printDocument(
        jobName: 'Salinan Resep ${salinan.nomorSalinan}',
        pageWidthMm: 210,
        pageHeightMm: 297,
        lines: lines,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(status == 'dialog_dibuka'
                ? 'Dialog cetak PDF Salinan Resep A4 dibuka.'
                : 'PDF $status'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal cetak Salinan Resep: $e')),
        );
      }
    }
  }

  Future<void> _serahkanKeKasir() async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _bannerMessage = null;
    });
    try {
      final detail = await widget.resepRepository.validasiSiapSerahKeKasir(widget.resepId,
          versiDiperiksa: _detail!.versiDiperiksa);
      final jumlah = await widget.resepRepository.jumlahSenama(detail.resep);
      if (!mounted || !await konfirmasiIdentitas(context, detail.resep, jumlah)) return;
      if (!mounted) return;
      await widget.resepRepository.validasiSiapSerahKeKasir(widget.resepId,
          versiDiperiksa: detail.versiDiperiksa);
      if (!mounted) return;
      widget.onSerahkanKeKasir?.call(detail);
      Navigator.of(context).pop(true);
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _bannerWarning = true;
        _bannerMessage = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _bannerWarning = true;
        _bannerMessage = 'Gagal menyerahkan resep ke Kasir: $e';
      });
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final r = detail?.resep;
    final canHandoff =
        r != null &&
        r.status == StatusResep.terskrin &&
        _alasanTahan == null && widget.onSerahkanKeKasir != null;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_submitting) Navigator.of(context).pop(_mutated);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(r?.nomorResep ?? 'Detail Resep'),
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: _submitting
                ? null
                : () => Navigator.of(context).pop(_mutated),
          ),
        ),
        bottomNavigationBar: !canHandoff || _loading || _error != null
            ? null
            : _buildHandoffBar(r),
        body: _loading
            ? const Center(
                child: CircularProgressIndicator(
                  semanticsLabel: 'Memuat detail resep',
                ),
              )
            : _error != null || detail == null
            ? _buildLoadError()
            : _buildBody(detail),
      ),
    );
  }

  Widget _buildLoadError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(
              Icons.error_outline,
              size: 44,
              color: AppTheme.dangerRed,
            ),
            const SizedBox(height: 12),
            Text(
              _error ?? 'Resep tidak ditemukan.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),
            ElevatedButton.icon(
              onPressed: _loadData,
              icon: const Icon(Icons.refresh),
              label: const Text('Coba Lagi'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHandoffBar(Resep resep) {
    return Material(
      color: AppTheme.surfaceWhite,
      child: SafeArea(
        top: false,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: AppTheme.borderSubtle)),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Icon(
                      Icons.verified_outlined,
                      size: 18,
                      color: AppTheme.submitTeal,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Resep terskrin',
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              color: AppTheme.submitTeal,
                              fontWeight: FontWeight.w700,
                            ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${resep.nomorResep} · Pasien ${resep.namaPasien}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppTheme.textSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  key: const Key('resep_serahkan_kasir_btn'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.submitTeal,
                    minimumSize: const Size.fromHeight(56),
                  ),
                  onPressed: _submitting ? null : _serahkanKeKasir,
                  icon: const Icon(Icons.point_of_sale),
                  label: const Text('Serahkan ke Kasir'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(ResepDetail detail) {
    final r = detail.resep;
    final isKasirOnly = _activeShiftUser?.peran == PeranPengguna.kasir;
    final apotekers = _licensedApotekerList;
    final adaTidakSesuai =
        _skrAdmin == StatusSkrining.tidakSesuai ||
        _skrFarm == StatusSkrining.tidakSesuai ||
        _skrKlin == StatusSkrining.tidakSesuai;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
      children: <Widget>[
        if (_bannerMessage != null) ...<Widget>[
          InfoBannerBox(
            key: const ValueKey<String>('resep_detail_banner'),
            isWarning: _bannerWarning,
            icon: _bannerWarning
                ? Icons.error_outline
                : Icons.check_circle_outline,
            text: _bannerMessage!,
          ),
          const SizedBox(height: 12),
        ],
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            r.nomorResep,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Tanggal resep: ${formatTanggalId(r.tanggalResep)}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    StatusPill(
                      text: r.status.label,
                      color: AppTheme.brandBlue,
                      filled: r.status == StatusResep.terskrin,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: <Widget>[
                    StatusPill(
                      text: '${r.golonganArsip.label} #${r.nomorUrutGolongan}',
                      color: const Color(0xFF1E40AF),
                    ),
                    StatusPill(
                      text: r.jenisResep.label,
                      color: AppTheme.submitTeal,
                    ),
                    if (r.tuslahEmbalase > 0)
                      StatusPill(
                        text: 'Tuslah ${formatRupiah(r.tuslahEmbalase)}',
                        color: const Color(0xFF0F766E),
                      ),
                  ],
                ),
                const Divider(height: 18),
                _buildInfoLine(
                  Icons.person_outline,
                  'Pasien',
                  '${r.namaPasien}'
                      '${r.usiaTahun != null ? ' | ${r.usiaTahun} thn' : ''}'
                      '${(r.jenisKelamin ?? '').isNotEmpty ? ' | ${r.jenisKelamin}' : ''}'
                      '${r.beratBadanGram != null ? ' | ${r.beratBadanGram} g' : ''}',
                ),
                if ((r.alamatPasien ?? '').isNotEmpty)
                  _buildInfoLine(
                    Icons.location_on_outlined,
                    'Alamat',
                    r.alamatPasien!,
                  ),
                _buildInfoLine(
                  Icons.medical_services_outlined,
                  'Dokter',
                  '${r.namaDokter}'
                      '${(r.sipDokter ?? '').isNotEmpty ? ' (SIP: ${r.sipDokter})' : ''}',
                ),
                _buildInfoLine(
                  Icons.repeat,
                  'Iter / arsip',
                  '${r.jumlahIterDokter}x iter | Resep asli '
                      '${r.resepAsliTersimpan ? 'tersimpan' : 'tidak tersimpan'}',
                ),
                if ((detail.namaApotekerSkrining ?? '').isNotEmpty)
                  _buildInfoLine(
                    Icons.verified_user_outlined,
                    'Diskrining oleh',
                    '${detail.namaApotekerSkrining} (SIPA: ${detail.sipaApotekerSkrining ?? '-'})',
                    boldValue: true,
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (_alasanTahan != null) Text(_alasanTahan!),
        if (_konflikRsp != null)
          const Text('Konflik resep. Skrining dan transaksi ditahan. Apoteker harus '
              'mencocokkan resep asli dengan kedua perangkat. Jika ragu, jangan lanjutkan.'),
        if (_perluRsp)
          OutlinedButton(
            key: const Key('pulihkan-rsp'),
            onPressed: _submitting ? null : () async {
              final ok = await konfirmasiPenanda(context, widget.resepRepository,
                  detail, apotekers, konflik: _konflikRsp);
              if (mounted && ok) await _loadData();
            },
            child: Text(_konflikRsp == null ? 'Perlu konfirmasi RSP oleh apoteker'
                : 'Periksa konflik resep dengan apoteker'),
          ),
        _buildSkriningCard(
          detail,
          isKasirOnly: isKasirOnly,
          apotekers: apotekers,
          adaTidakSesuai: adaTidakSesuai,
        ),
        const SizedBox(height: 12),
        // Log Komunikasi Dokter Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Expanded(
                      child: Text(
                        'Log Komunikasi Dokter',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.brandBlue,
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const Key('resep_tambah_komunikasi_btn'),
                      onPressed: isKasirOnly ? null : _openKomunikasiDialog,
                      icon: const Icon(Icons.add_call, size: 18),
                      label: const Text('Catat Log'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (detail.komunikasiList.isEmpty)
                  const Text(
                    'Belum ada log komunikasi dokter.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  )
                else
                  ...detail.komunikasiList.map((k) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppTheme.fieldFill,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              '${k.kanal.label} | ${k.lawanBicara} | ${k.waktu}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(k.hasil, style: const TextStyle(fontSize: 13)),
                          ],
                        ),
                      ),
                    );
                  }),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        // Daftar Item & Peracikan Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  'Daftar Obat, Peracikan, & Etiket',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.brandBlue,
                  ),
                ),
                const SizedBox(height: 8),
                ...detail.items.map((itemDetail) {
                  final item = itemDetail.item;
                  final rac = itemDetail.racikan;
                  final budExpired =
                      rac != null && rac.isAktif && rac.isBudExpiredOn(_now());
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        border: Border.all(color: AppTheme.borderSubtle),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '${itemDetail.namaObat}${item.isRacikan ? ' [Racikan]' : ''}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            '${item.qtyInput} ${itemDetail.namaSatuan} (${item.qtyDasar} unit dasar)'
                            '${(item.signa ?? '').isNotEmpty ? ' | Signa: ${item.signa}' : ''}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                          if (rac != null && rac.isAktif) ...<Widget>[
                            const Divider(height: 12),
                            Text(
                              'Sediaan: ${rac.bentuk.label} (${rac.jumlahSediaan} ${rac.satuanSediaan}) | Etiket: ${rac.warnaEtiket.label}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: 8),
                            InfoBannerBox(
                              isWarning: budExpired,
                              icon: budExpired
                                  ? Icons.warning_amber
                                  : Icons.schedule_outlined,
                              text:
                                  'BUD: ${rac.budTanggal} (${rac.budHari} hari)'
                                  '${budExpired ? '\nLewat BUD. Racikan tidak boleh diserahkan.' : ''}',
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Bahan sudah dipakai. Racikan tidak bisa dibatalkan. '
                              'Jika tidak jadi diserahkan, pisahkan untuk ditangani apoteker.\n'
                              'Dasar BUD: ${rac.dasarBud}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            Text(
                              'Cara Simpan: ${rac.caraSimpan}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            if (rac.kocokDahulu)
                              const Text(
                                'KOCOK DAHULU sebelum dipakai',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFFB45309),
                                  fontSize: 12,
                                ),
                              ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: <Widget>[
                                OutlinedButton.icon(
                                  onPressed: () =>
                                      _openEtiketPreview(itemDetail, rac),
                                  icon: const Icon(
                                    Icons.label_outline,
                                    size: 18,
                                  ),
                                  label: const Text('Pratinjau & Cetak Etiket'),
                                ),
                              ],
                            ),
                          ] else if (item.isRacikan &&
                              !isKasirOnly &&
                              r.status != StatusResep.diserahkan) ...<Widget>[
                            const SizedBox(height: 6),
                            ElevatedButton.icon(
                              key: Key('racik_btn_${item.id}'),
                              onPressed: _alasanTahan != null || _perluRsp || r.status != StatusResep.terskrin
                                  ? null
                                  : () => _openPeracikanDialog(itemDetail),
                              icon: const Icon(
                                Icons.science_outlined,
                                size: 18,
                              ),
                              label: const Text('Racik Sediaan & Hitung BUD'),
                            ),
                            if (_perluRsp)
                              const Text('Gunakan Perlu konfirmasi RSP oleh apoteker '
                                  'pada resep ini sebelum meracik.'),
                          ],
                        ],
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        // Salinan Resep / Iter Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Expanded(
                      child: Text(
                        'Salinan Resep & Iter (APJ)',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.brandBlue,
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const Key('resep_buat_salinan_btn'),
                      onPressed: isKasirOnly ? null : _openSalinanResepDialog,
                      icon: const Icon(Icons.copy_all_outlined, size: 18),
                      label: const Text('Buat Salinan'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (detail.salinanList.isEmpty)
                  const Text(
                    'Belum ada Salinan Resep / Iter yang diterbitkan.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  )
                else
                  ...detail.salinanList.map((s) {
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${s.nomorSalinan} (${s.jenis.label}${s.iterKe > 0 ? ' #${s.iterKe}' : ''})',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        'Status: ${s.statusPenyerahan.label} | ${s.waktuDibuat}',
                      ),
                      trailing: IconButton(
                        tooltip: 'Cetak A4',
                        onPressed: () => _printSalinanA4(s),
                        icon: const Icon(Icons.print_outlined),
                      ),
                    );
                  }),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildInfoLine(
    IconData icon,
    String label,
    String value, {
    bool boldValue = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 18, color: AppTheme.textSecondary),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: <TextSpan>[
                  TextSpan(
                    text: '$label: ',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  TextSpan(
                    text: value,
                    style: boldValue
                        ? const TextStyle(fontWeight: FontWeight.w600)
                        : null,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSkriningCard(
    ResepDetail detail, {
    required bool isKasirOnly,
    required List<Pengguna> apotekers,
    required bool adaTidakSesuai,
  }) {
    final r = detail.resep;
    final selesai = [
      _skrAdmin,
      _skrFarm,
      _skrKlin,
    ].where((status) => status != StatusSkrining.belum).length;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'Skrining Resep 3 Aspek',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: AppTheme.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Text(
              'PMK 73/2016 & PerBPOM 5/2026',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 10),
            if (isKasirOnly)
              const InfoBannerBox(
                isWarning: true,
                text:
                    'Peran Kasir tidak berwenang melakukan skrining resep. Wewenang ada pada APJ atau Apoteker Pendamping ber-SIPA aktif.',
              )
            else ...<Widget>[
              Text(
                '$selesai dari 3 aspek sudah dinilai',
                style: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              if (apotekers.isNotEmpty) ...<Widget>[
                DropdownButtonFormField<String>(
                  key: ValueKey<String?>(_selectedApotekerId),
                  initialValue: _selectedApotekerId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Apoteker Penanggung Skrining *',
                  ),
                  items: apotekers
                      .map(
                        (u) => DropdownMenuItem<String>(
                          value: u.id,
                          child: Text(
                            '${u.nama} (${u.peran.label} | SIPA ${u.nomorSipa ?? '-'})',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setState(() => _selectedApotekerId = v),
                ),
                const SizedBox(height: 12),
              ],
              _buildSkriningRow(
                keyPrefix: 'admin',
                label: '1. Aspek Administratif',
                value: _skrAdmin,
                controller: _catAdminCtrl,
                onChanged: (v) => setState(() => _skrAdmin = v),
              ),
              const SizedBox(height: 8),
              _buildSkriningRow(
                keyPrefix: 'farm',
                label: '2. Aspek Farmasetik',
                value: _skrFarm,
                controller: _catFarmCtrl,
                onChanged: (v) => setState(() => _skrFarm = v),
              ),
              const SizedBox(height: 8),
              _buildSkriningRow(
                keyPrefix: 'klin',
                label: '3. Aspek Klinis',
                value: _skrKlin,
                controller: _catKlinCtrl,
                onChanged: (v) => setState(() => _skrKlin = v),
              ),
              if (adaTidakSesuai && detail.komunikasiList.isEmpty) ...<Widget>[
                const SizedBox(height: 10),
                const InfoBannerBox(
                  isWarning: true,
                  icon: Icons.phone_in_talk_outlined,
                  text:
                      'Ada aspek Tidak Sesuai: Apoteker wajib menghubungi dokter dan mencatat Log Komunikasi Dokter di bawah sebelum status boleh menjadi Terskrin.',
                ),
              ],
              if (r.status != StatusResep.diserahkan &&
                  r.status != StatusResep.dibatalkan) ...<Widget>[
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    if (_konflikRsp == null)
                      TextButton(
                        key: const Key('batal-resep'),
                        onPressed: _submitting || apotekers.isEmpty
                            ? null : () => _simpanSkrining(StatusResep.dibatalkan),
                        child: const Text('Batalkan resep'),
                      ),
                    OutlinedButton(
                      onPressed: _submitting
                          ? null
                          : () => _simpanSkrining(StatusResep.ditangguhkan),
                      child: const Text('Tangguhkan'),
                    ),
                    ElevatedButton(
                      key: const Key('resep_simpan_terskrin_btn'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.submitTeal,
                      ),
                      onPressed: _submitting
                          ? null
                          : () => _simpanSkrining(StatusResep.terskrin),
                      child: const Text('Simpan Terskrin'),
                    ),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSkriningRow({
    required String keyPrefix,
    required String label,
    required StatusSkrining value,
    required TextEditingController controller,
    required ValueChanged<StatusSkrining> onChanged,
  }) {
    final (indicator, color) = switch (value) {
      StatusSkrining.belum => (Icons.pending_outlined, AppTheme.textSecondary),
      StatusSkrining.sesuai => (
        Icons.check_circle_outline,
        AppTheme.submitTeal,
      ),
      StatusSkrining.tidakSesuai => (Icons.warning_amber, AppTheme.warningText),
      StatusSkrining.tidakBerlaku => (
        Icons.remove_circle_outline,
        AppTheme.textSecondary,
      ),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppTheme.canvasBg,
        border: Border.all(color: AppTheme.borderSubtle),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(indicator, size: 20, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<StatusSkrining>(
              key: ValueKey<String>('skr_${keyPrefix}_${value.dbValue}'),
              initialValue: value,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Status aspek'),
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: color,
                fontWeight: FontWeight.w600,
              ),
              items: StatusSkrining.values
                  .map(
                    (st) => DropdownMenuItem<StatusSkrining>(
                      value: st,
                      child: Text(st.label),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                if (v != null) onChanged(v);
              },
            ),
            const SizedBox(height: 8),
            TextField(
              key: Key('skr_${keyPrefix}_catatan'),
              controller: controller,
              decoration: InputDecoration(
                labelText: value == StatusSkrining.tidakSesuai
                    ? 'Catatan Ketidaksesuaian $label *'
                    : 'Catatan $label (Opsional)',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
