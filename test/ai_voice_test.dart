import 'package:flutter_test/flutter_test.dart';
import 'package:localbiz_ai/ai/intent/product_matcher.dart';
import 'package:localbiz_ai/ai/local_llm/llm_service.dart';
import 'package:localbiz_ai/ai/voice/speech_text.dart';

import 'helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Speech text preparation', () {
    test('currency and units are spoken naturally', () {
      expect(SpeechText.prepare('Rice retail price is ₹60 per kg.', 'en'),
          'Rice retail price is 60 rupees per kg.');
      expect(SpeechText.prepare('5 kg Rice added. Amount ₹300. Bill total ₹1,200.50.', 'en'),
          '5 kilograms Rice added. Amount 300 rupees. Bill total 1200 rupees 50 paise.');
    });
    test('other languages use their own words', () {
      expect(SpeechText.prepare('चावल की कीमत ₹60 प्रति kg है.', 'hi'),
          'चावल की कीमत 60 रुपये प्रति kg है.');
      expect(SpeechText.prepare('அரிசி 5 kg ₹60', 'ta'), 'அரிசி 5 கிலோ 60 ரூபாய்');
    });
  });

  group('LLM helpers', () {
    final refs = ProductMatcher.build([
      {'id': 1, 'name': 'Rice', 'alt_names': '', 'unit': 'kg'},
      {'id': 2, 'name': 'Sugar', 'alt_names': '', 'unit': 'kg'},
    ]);
    test('JSON is found inside chatty output', () {
      final m = LocalLlmService.extractJson(
          'Sure! {"intent":"price_query","product_id":1} hope that helps');
      expect(m!['intent'], 'price_query');
      expect(m['product_id'], 1);
      expect(LocalLlmService.extractJson('no json here'), isNull);
      expect(LocalLlmService.extractJson('{broken'), isNull);
      expect(LocalLlmService.extractJson(null), isNull);
    });
    test('prompt lists products and uses the model template', () {
      final gemma = LocalLlmService.buildPrompt('gemma-2b-it.bin', 'arisi 5 kilo podu', refs);
      expect(gemma.startsWith('<start_of_turn>user'), isTrue);
      expect(gemma.contains('1: Rice'), isTrue);
      expect(gemma.contains('Message: "arisi 5 kilo podu"'), isTrue);
      final qwen = LocalLlmService.buildPrompt('Qwen2.5-0.5B.task', 'x', refs);
      expect(qwen.contains('<|im_start|>user'), isTrue);
      final plain = LocalLlmService.buildPrompt('model.task', 'x', refs);
      expect(plain.startsWith('You are the command parser'), isTrue);
    });
    test('quotes in the message cannot break the prompt', () {
      final p = LocalLlmService.buildPrompt('model.task', 'say "hi" now', refs);
      expect(p.contains('Message: "say \'hi\' now"'), isTrue);
    });
  });

  group('Assistant with an AI helper', () {
    late Fixture f;
    setUp(() async {
      f = await Fixture.create();
      await f.seedBasics();
    });
    tearDown(() async => f.close());

    test('an unclear sentence is understood through a validated AI intent', () async {
      var asked = 0;
      final e = f.engine(llm: (text, refs) async {
        asked++;
        return {'intent': 'price_query', 'product_id': 1};
      });
      final r = await e.handle('how costly is that white grain thing');
      expect(asked, 1);
      expect(e.usedAi, isTrue);
      expect(r.text, contains('₹60'));
    });
    test('the AI is not asked when the normal engine understands', () async {
      var asked = 0;
      final e = f.engine(llm: (text, refs) async {
        asked++;
        return {'intent': 'price_query', 'product_id': 2};
      });
      final r = await e.handle('Rice price enna?');
      expect(asked, 0);
      expect(e.usedAi, isFalse);
      expect(r.text, contains('₹60'));
    });
    test('invalid or invented AI output is ignored', () async {
      for (final bad in <Map<String, Object?>?>[
        {'intent': 'delete_everything'},
        {'intent': 'price_query', 'product_id': 999},
        {'intent': 'add_to_bill', 'product_id': 1, 'qty': -5},
        null,
      ]) {
        final e = f.engine(llm: (text, refs) async => bad);
        final r = await e.handle('zzz qqq');
        expect(r.text, contains('did not understand'), reason: '$bad');
        expect(e.usedAi, isFalse);
      }
    });
    test('AI cannot bypass permissions', () async {
      final emp = await f.employee();
      final e = f.engine(
          session: emp,
          llm: (text, refs) async =>
              {'intent': 'price_set', 'product_id': 1, 'amount': 1, 'price_type': 'wholesale'});
      final r = await e.handle('zzz qqq');
      expect(r.pending, isNull);
      expect(await f.pricing.getWholesale(f.owner, 1), 4500);
    });
    test('AI cannot change money without confirmation', () async {
      final e = f.engine(
          llm: (text, refs) async => {'intent': 'price_set', 'product_id': 1, 'amount': 99});
      final r = await e.handle('zzz qqq');
      expect(r.pending, isNotNull); // still needs the owner to confirm
      expect(await f.pricing.getRetail(1), 6000);
    });
  });

  group('Voice alternatives', () {
    test('the transcription the engine understands is used', () async {
      final f = await Fixture.create();
      await f.seedBasics();
      final e = f.engine();
      // the recogniser's first guess is wrong, a later alternative is right
      final r = await e.handleVoice(['Marry price enna', 'Rice price enna', 'Rise pries']);
      expect(r.text, contains('₹60'));
      await f.close();
    });
    test('a single candidate is handled directly', () async {
      final f = await Fixture.create();
      await f.seedBasics();
      final r = await f.engine().handleVoice(['Sugar stock evlo?']);
      expect(r.text, 'Sugar stock is 10 kg.');
      await f.close();
    });
  });

  group('Tanglish replies', () {
    test('Roman text is shown, Tamil script is prepared for the Tamil voice', () async {
      final f = await Fixture.create();
      await f.seedBasics();
      final r = await f.engine(lang: 'ta_en').handle('Rice price enna?');
      expect(r.text, contains('vilai'));
      expect(r.spoken, contains('விலை'));
      expect(r.text, contains('₹60'));
      await f.close();
    });
  });
}
