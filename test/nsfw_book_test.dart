import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nai_huishi/data/nsfw_book.dart';

import 'support/chat_memory_fake.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final sample = jsonEncode({
    'entries': [
      for (final (id, keywords) in [
        (7, ['green_eyes', '蓝天', 'blue sky']),
        (2, ['Watercolor', '蓝天']),
        (5, ['sun', 'Sun', '星空']),
      ])
        {
          'id': id,
          'title': 'entry $id',
          'source': 'fixture',
          'keywords': keywords,
          'content': 'matched entry $id',
        },
    ],
  });

  test(
      'indexed matching preserves word boundaries, substrings, order and limits',
      () {
    final book = NsfwBook()..loadFromString(sample);
    Iterable<int> ids(String input) => book.match(input).map((e) => e.id);
    expect(ids('sunrise watercolor2 _sun green_eyes_extra'), isEmpty);
    expect(ids('中文SUN，Green_Eyes'), [5, 7]);
    expect(ids('BLUE SKY and WATERCOLOR'), [2, 7]);
    expect(ids('晴朗蓝天，星空 sun sun'), [2, 5, 7]);
    expect(book.match('蓝天 sun', maxResults: 1).single.id, 2);
    expect(book.match('蓝天 sun', maxTotalLength: 16).single.id, 2);
    book.unload();
    expect(book.entryCount, 0);
    expect(ids('sun'), isEmpty);
  });

  test('opening history does not wait for the book, first send uses the index',
      () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final pending = Completer<ByteData?>();
    var reads = 0;
    messenger.setMockMessageHandler('flutter/assets', (message) async {
      if (utf8.decode(Uint8List.sublistView(message!)) !=
          NsfwBook.defaultAssetPath) {
        return null;
      }
      reads++;
      return pending.future;
    });
    addTearDown(() => messenger.setMockMessageHandler('flutter/assets', null));
    final h = createChatMemoryHarness();
    addTearDown(h.dispose);
    final vm = h.viewModel;
    await Future.wait([vm.ensureInitialized(), vm.ensureInitialized()]);
    expect(vm.activeSessionId, isNotNull);
    expect(vm.isLoading, isFalse);
    expect(reads, 1);
    expect(vm.nsfwBook.isLoaded, isFalse);
    final send = vm.sendUserMessage('watercolor');
    await Future<void>.delayed(Duration.zero);
    expect(h.api.mainCalls, isEmpty);
    pending.complete(ByteData.sublistView(utf8.encode(sample)));
    await send;
    expect(vm.nsfwBook.entryCount, 3);
    expect(h.api.mainCalls.single.messages.toString(),
        contains('matched entry 2'));
  });
}
