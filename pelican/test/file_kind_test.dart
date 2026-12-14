import 'package:ferry/core/protocol.dart';
import 'package:test/test.dart';

/// 文件类型识别决定了接收端存到哪、列表里显示什么图标。
/// 判错的后果很具体：把 PDF 当图片塞进相册会直接失败，
/// 把 APK 存进相册用户永远找不到。
void main() {
  group('文件大类识别', () {
    test('图片与视频', () {
      expect(kindOf('image/jpeg', 'a.jpg'), FileKind.image);
      expect(kindOf('image/heic', 'a.heic'), FileKind.image);
      expect(kindOf('video/mp4', 'a.mp4'), FileKind.video);
      expect(kindOf('video/quicktime', 'a.mov'), FileKind.video);
    });

    test('音频', () {
      expect(kindOf('audio/mpeg', 'a.mp3'), FileKind.audio);
      expect(kindOf('audio/flac', 'a.flac'), FileKind.audio);
    });

    test('文档', () {
      expect(kindOf('application/pdf', 'a.pdf'), FileKind.document);
      expect(
        kindOf(
          'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
          'a.docx',
        ),
        FileKind.document,
      );
      expect(kindOf('text/plain', 'a.txt'), FileKind.document);
    });

    test('压缩包与安装包', () {
      expect(kindOf('application/zip', 'a.zip'), FileKind.archive);
      expect(kindOf('application/x-7z-compressed', 'a.7z'), FileKind.archive);
      expect(
        kindOf('application/vnd.android.package-archive', 'a.apk'),
        FileKind.apk,
      );
    });

    test('未知类型落到 other', () {
      expect(kindOf('application/octet-stream', 'a.bin'), FileKind.other);
    });

    test('MIME 认不出来时按扩展名兜底', () {
      // 有些选择器给出的 MIME 是 octet-stream，但文件名是对的。
      expect(kindOf('application/octet-stream', 'photo.JPG'), FileKind.image);
      expect(kindOf('application/octet-stream', 'clip.mp4'), FileKind.video);
      expect(kindOf('application/octet-stream', 'song.flac'), FileKind.audio);
      expect(kindOf('application/octet-stream', 'app.apk'), FileKind.apk);
    });
  });

  group('扩展名映射', () {
    test('常见办公与压缩格式都有 MIME', () {
      expect(mimeFor('a.pdf'), 'application/pdf');
      expect(mimeFor('a.docx'), contains('wordprocessingml'));
      expect(mimeFor('a.xlsx'), contains('spreadsheetml'));
      expect(mimeFor('a.pptx'), contains('presentationml'));
      expect(mimeFor('a.zip'), 'application/zip');
      expect(mimeFor('a.apk'), 'application/vnd.android.package-archive');
    });

    test('大小写不敏感', () {
      expect(mimeFor('a.PDF'), 'application/pdf');
      expect(mimeFor('a.JpG'), 'image/jpeg');
    });

    test('无扩展名不抛异常', () {
      expect(mimeFor('README'), 'application/octet-stream');
      expect(kindOf('application/octet-stream', 'README'), FileKind.other);
    });
  });
}
