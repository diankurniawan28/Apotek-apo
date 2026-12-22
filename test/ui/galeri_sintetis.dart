import 'dart:convert';

// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
class GaleriSintetis extends FileSelectorPlatform {
  XFile? gambar;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    return gambar ?? XFile.fromData(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgrfgK'
      'AAH4AXPJer0OAAAAAElFTkSuQmCC',
    ), name: 'sintetis.png');
  }
}
