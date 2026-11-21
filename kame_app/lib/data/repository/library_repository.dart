import 'dart:typed_data';
import '../../core/models.dart';
abstract class LibraryRepository {
  Future<List<Book>> books();
  Future<BookManifest> manifest(String id);
  Future<Uint8List> page(String id,int index);
  Future<void> saveProgress(String id,Map<String,dynamic> position,double fraction);
  Future<void> resetProgress(List<String> ids);
  Future<ReaderSettings> settings();
  Future<void> saveSettings(ReaderSettings value);
  Future<void> scan();
}
