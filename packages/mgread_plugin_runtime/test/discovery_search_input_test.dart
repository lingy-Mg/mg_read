/// Exercises inline input validation and decoding across the real Node/Facade boundary.
library;

import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'test_paths.dart';

final class _Binding extends LiveTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

void main() {
  _Binding();
  test(
    'decodes a source-declared search input and rejects invalid labels',
    () async {
      const channel = MethodChannel('mgread_plugin_runtime/browser_session');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var shown = false;
      var closed = false;
      String? address;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        switch (call.method) {
          case 'create':
            expect(args['pluginId'], isNot('org.test.input'));
            return 'test-form-window';
          case 'show':
            shown = true;
            return null;
          case 'isVisible':
            return shown;
          case 'load':
            address = args['url'] as String;
            final uri = Uri.parse(address!);
            expect(uri.host, '127.0.0.1');
            final http = HttpClient();
            try {
              final page = await (await http.getUrl(uri)).close();
              expect(
                await page.transform(utf8.decoder).join(),
                contains('mgreadDialog'),
              );
              final post = await http.postUrl(uri);
              post.headers.set('Origin', uri.origin);
              post.headers.set('Content-Type', 'application/json');
              post.write(
                jsonEncode({
                  'state': 'done',
                  'value': {'answer': 'ok'},
                }),
              );
              expect((await post.close()).statusCode, 204);
            } finally {
              http.close();
            }
            return null;
          case 'executeScript':
            if ((args['script'] as String).contains(
              'readyState:document.readyState',
            )) {
              return jsonEncode(
                jsonEncode({
                  'readyState': 'complete',
                  'nonce': null,
                  'href': address,
                }),
              );
            }
            return jsonEncode(
              args['script'] == 'document.readyState' ? 'complete' : address,
            );
          case 'dispose':
            closed = true;
            return null;
          case 'hide':
          case 'updateStatus':
          case 'stop':
            return null;
          default:
            throw StateError(call.method);
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final root = await Directory.systemTemp.createTemp(
        'mgread-discovery-input-',
      );
      final plugin = Directory.fromUri(
        root.uri.resolve('plugins/org.test.input/'),
      );
      final version = Directory.fromUri(plugin.uri.resolve('versions/1.0.0/'));
      await Directory.fromUri(
        version.uri.resolve('dist/'),
      ).create(recursive: true);
      await File.fromUri(version.uri.resolve('package.json')).writeAsString(
        jsonEncode({
          'name': '@mgread-plugin/input',
          'version': '1.0.0',
          'type': 'module',
          'main': 'dist/index.mjs',
          'engines': {'node': '>=24'},
          'mgread': {
            'schemaVersion': 1,
            'id': 'org.test.input',
            'displayName': 'Input fixture',
            'sourceUrl': 'https://fixture.example/',
            'pluginApi': 1,
            'account': {'version': 1, 'mode': 'form'},
            'contentKinds': ['audio'],
          },
        }),
      );
      await File.fromUri(
        version.uri.resolve('package-lock.json'),
      ).writeAsString(
        jsonEncode({
          'name': '@mgread-plugin/input',
          'version': '1.0.0',
          'lockfileVersion': 3,
          'packages': {
            '': {'name': '@mgread-plugin/input', 'version': '1.0.0'},
          },
        }),
      );
      await File.fromUri(
        version.uri.resolve('dist/index.mjs'),
      ).writeAsString(_source);
      await File.fromUri(
        plugin.uri.resolve('pending'),
      ).writeAsString('1.0.0\n');
      final runtime = PluginRuntime.desktopForTesting(
        runtimeRepositoryRoot: nodeRuntimeRepositoryRoot,
        runtimeDataRoot: root,
      );
      addTearDown(() async {
        await runtime.debugDispose();
        await root.delete(recursive: true);
      });
      final installed = (await runtime.invoke(
        const InstalledPluginsInvocation(),
      )).single;
      expect(installed.account?.usesForm, isTrue);
      const session = 'fixture-session-001';
      const source = 'org.test.input';
      final ordinary = await runtime.invoke(
        const SourceContentInvocation(
          pluginId: source,
          id: 'album',
          chapterId: 'track',
        ),
      );
      expect(ordinary.audioUsage, isNull);
      final metered = await runtime.invoke(
        const SourceContentInvocation(
          pluginId: source,
          id: 'album',
          chapterId: 'track',
          playbackSession: session,
        ),
      );
      expect(metered.audioUsage!.remainingMs, 12000);
      final usage = await runtime.invoke(
        SourceAudioUsageInvocation(
          pluginId: source,
          session: session,
          scope: metered.audioUsage!.scope,
          action: PluginAudioUsageAction.open,
          playedMs: 0,
        ),
      );
      expect(usage.stop, isFalse);
      expect(usage.remainingMs, 12000);
      final exhausted = await runtime.invoke(
        SourceAudioUsageInvocation(
          pluginId: source,
          session: session,
          scope: metered.audioUsage!.scope,
          action: PluginAudioUsageAction.settle,
          playedMs: 12000,
        ),
      );
      expect(exhausted.stop, isTrue);
      expect(exhausted.message, '余额不足');
      final status = await runtime.invoke(
        const SourceAccountInvocation(
          pluginId: 'org.test.input',
          action: PluginAccountAction.state,
        ),
      );
      expect(status.status, PluginAccountStatus.signedOut);
      expect(
        (status.content as PluginDiscoveryDocumentResult)
            .document
            .components
            .single,
        isA<PluginDiscoveryFormDialogComponent>(),
      );
      final result =
          await runtime.invoke(
                const SourceDiscoverInvocation(pluginId: 'org.test.input'),
              )
              as PluginDiscoveryDocumentResult;
      final input =
          result.document.components.single
              as PluginDiscoverySearchInputComponent;
      expect(input.id, 'url');
      expect(input.label, '视频链接');
      expect(input.placeholder, 'BV…');
      expect(input.submitLabel, '读取音频');
      final formPage =
          await runtime.invoke(
                const SourceDiscoverInvocation(
                  pluginId: 'org.test.input',
                  target: 'form',
                ),
              )
              as PluginDiscoveryDocumentResult;
      final form =
          formPage.document.components.single
              as PluginDiscoveryFormDialogComponent;
      expect(form.fields.single.kind, PluginDialogFieldKind.phone);
      final reply = await runtime.invoke(
        SourceDialogInvocation(
          pluginId: 'org.test.input',
          id: form.id,
          action: PluginDialogAction.request,
          values: const {'phone': '1234'},
        ),
      );
      expect(reply.state, PluginDialogState.stay);
      expect(reply.retryAfterSeconds, 60);
      expect(shown, isTrue);
      expect(closed, isTrue);
      await expectLater(
        runtime.invoke(
          SourceDialogInvocation(
            pluginId: 'org.test.input',
            id: form.id,
            action: PluginDialogAction.cancel,
            values: const {'phone': '1234'},
          ),
        ),
        throwsA(isA<PluginRuntimeException>()),
      );
      await expectLater(
        runtime.invoke(
          const SourceDiscoverInvocation(
            pluginId: 'org.test.input',
            target: 'invalid',
          ),
        ),
        throwsA(isA<PluginRuntimeException>()),
      );
    },
  );
}

const _source = r'''
let ctx;
export const account = {
  async getState(){return {status:'signedOut',components:(await discover({target:'form'})).document.components};},
  async getPage(){throw new Error();}
};
export function activate(context) {ctx=context;}
export async function discover(request) {
  if(request.target==='form') return {kind:'document',document:{components:[{
    type:'formDialog',id:'login',label:'登录',title:'短信登录',description:null,requestLabel:'发送',submitLabel:'登录',
    fields:[{id:'phone',label:'手机',kind:'phone',maxLength:16}]
  }]}};
  if(request.dialog?.values.phone==='1234' &&
    (await ctx.dialog.openWebView({title:'验证',html:'<!doctype html><p>challenge</p>',timeoutMs:8000})).answer==='ok') return {kind:'document',document:{components:[]},
    dialogReply:{state:'stay',message:'已发送',retryAfterSeconds:60}};
  return {kind:'document', document:{components:[{
    type:'searchInput', id:'url', label:request.target === 'invalid' ? null : '视频链接', placeholder:'BV…', submitLabel:'读取音频'
  }]}};
}
export function search() {}
export function searchSuggestions() { return {items:[], nextCursor:null, totalCount:0}; }
export function getDetail() {}
export function getChapters() {}
export function getContent({chapterId,playbackSession}) {
  return {chapterId,contentKind:'audio',title:null,updatedAt:null,text:null,pages:[],
    media:{url:ctx.resource.proxy({kind:'audio',url:'https://fixture.example/1.mp3',headers:{}}),headers:{},
      resourceType:'audio',resourcePolicy:'sessionOnly',expiresAt:null,mimeType:'audio/mpeg'},
    ...(playbackSession ? {audioUsage:{scope:'fixture-scope-0001',notice:'按听时播放',remainingMs:12000}} : {})};
}
export async function audioUsage({playedMs}) {
  return playedMs>=12000 ? {status:'stop',remainingMs:0,message:'余额不足'} : {status:'ok',remainingMs:12000-playedMs,message:null};
}
''';
