/// Real desktop Runtime and typed Flutter Facade with an isolated browser double.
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
    'desktop account metadata, protected window, profile, shelf and local logout',
    () async {
      const channel = MethodChannel('mgread_plugin_runtime/browser_session');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? profile;
      late Directory profileRoot;
      String? address;
      var shown = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        switch (call.method) {
          case 'create':
            profile = args['pluginId'] as String;
            profileRoot = Directory(args['profilePath'] as String);
            return 'test-account-window';
          case 'show':
            shown = true;
            return null;
          case 'isVisible':
            return shown;
          case 'load':
            address = args['url'] as String;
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
          case 'hide':
            shown = false;
            return null;
          case 'updateStatus':
          case 'stop':
            return null;
          default:
            throw StateError(call.method);
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      const id = 'org.test.website';
      final root = await Directory.systemTemp.createTemp('mgread-account-');
      final plugin = Directory.fromUri(root.uri.resolve('plugins/$id/'));
      final version = Directory.fromUri(plugin.uri.resolve('versions/1.0.0/'));
      await Directory.fromUri(
        version.uri.resolve('dist/'),
      ).create(recursive: true);
      final data = {
        'name': '@mgread-plugin/website',
        'version': '1.0.0',
        'type': 'module',
        'main': 'dist/index.mjs',
        'engines': {'node': '>=24'},
        'mgread': {
          'schemaVersion': 1,
          'pluginApi': 1,
          'id': id,
          'displayName': '示例',
          'sourceUrl': 'https://example.invalid/',
          'contentKinds': ['novel'],
          'account': {
            'version': 1,
            'loginUrl': 'https://example.invalid/',
            'reads': [
              {
                'id': 'me',
                'url': 'https://example.invalid/me',
                'method': 'GET',
              },
            ],
          },
          'navigation': {
            'bottom': [
              {
                'id': 'shelf',
                'label': '云书架',
                'icon': 'books',
                'insertBefore': 'profile',
                'visibleWhen': 'active',
                'page': {'kind': 'account', 'target': 'shelf'},
              },
            ],
          },
        },
      };
      await File.fromUri(
        version.uri.resolve('package.json'),
      ).writeAsString(jsonEncode(data));
      await File.fromUri(
        version.uri.resolve('package-lock.json'),
      ).writeAsString(
        jsonEncode({
          'name': data['name'],
          'version': '1.0.0',
          'lockfileVersion': 3,
          'packages': {
            '': {'name': data['name'], 'version': '1.0.0'},
          },
        }),
      );
      await File.fromUri(version.uri.resolve('dist/index.mjs')).writeAsString(
        """
      export function activate(){} export function discover(){} export function getChapters(){}
      export function search(){} export function getDetail(){} export function getContent(){}
      export const account={
        async getState(){return {status:'signedIn',components:[{id:'user',type:'profileCard',name:'小禾',badge:null,avatarUrl:null,subtitle:null,details:[]}]};},
        async getPage({target}){return {kind:'document',document:{components:[{type:'text',id:'summary',text:target}]}};}
      };
    """,
      );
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
      expect(installed.account!.bottom.single.label, '云书架');
      Future<PluginAccountResult> action(
        PluginAccountAction op, [
        String? target,
      ]) => runtime.invoke(
        SourceAccountInvocation(pluginId: id, action: op, target: target),
      );
      expect(
        (await action(PluginAccountAction.state)).status,
        PluginAccountStatus.signedOut,
      );
      expect(profile, isNull);
      await action(PluginAccountAction.login);
      expect(profile, isNot(id));
      expect(shown, isTrue);
      expect(address, 'https://example.invalid/');
      final info = await action(PluginAccountAction.state);
      expect(info.status, PluginAccountStatus.signedIn);
      final header = (info.content as PluginDiscoveryDocumentResult)
          .document
          .components
          .single;
      expect((header as PluginDiscoveryProfileCardComponent).name, '小禾');
      await action(PluginAccountAction.close);
      expect(shown, isFalse);
      expect(await profileRoot.exists(), isTrue);
      final page = await action(
        PluginAccountAction.page,
        installed.account!.bottom.single.target,
      );
      final summary = (page.content as PluginDiscoveryDocumentResult)
          .document
          .components
          .single;
      expect((summary as PluginDiscoveryTextComponent).text, 'shelf');
      await action(PluginAccountAction.logout);
      expect(await profileRoot.exists(), isFalse);
      expect(
        (await action(PluginAccountAction.state)).status,
        PluginAccountStatus.signedOut,
      );
    },
    skip: !Platform.isWindows,
  );
}
