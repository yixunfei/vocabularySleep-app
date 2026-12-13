import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// Keep the native Windows picker and prefill only the sandbox location.
class WindowsReadingArchivePicker extends FilePickerWindows {
  WindowsReadingArchivePicker(this.directory);

  final String directory;
  final selections = <String?>[];
  String? importDialogTitle;
  String? importDirectory;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    final path = await super.saveFile(
      dialogTitle: dialogTitle,
      fileName: '已保存 材料.json',
      initialDirectory: directory,
      type: type,
      allowedExtensions: allowedExtensions,
      bytes: bytes,
      lockParentWindow: lockParentWindow,
    );
    selections.add(path);
    return path;
  }

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
    int compressionQuality = 0,
  }) async {
    final result = await super.pickFiles(
      dialogTitle: importDialogTitle ?? dialogTitle,
      initialDirectory: importDirectory ?? directory,
      type: type,
      allowedExtensions: allowedExtensions,
      onFileLoading: onFileLoading,
      allowMultiple: allowMultiple,
      withData: withData,
      withReadStream: withReadStream,
      lockParentWindow: lockParentWindow,
      readSequential: readSequential,
      compressionQuality: compressionQuality,
    );
    selections.add(result?.files.single.path);
    return result;
  }
}
