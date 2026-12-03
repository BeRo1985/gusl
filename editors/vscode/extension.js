'use strict';

const vscode = require('vscode');
const { LanguageClient, TransportKind } = require('vscode-languageclient/node');

let client;

function options() {
  const config = vscode.workspace.getConfiguration('gusl');
  return Object.fromEntries(['modulePaths', 'target', 'spirvVersion', 'glslVersion', 'glslCompatibility',
    'paramsAsPushConstants', 'autoParamPushLimit', 'capabilities', 'profiles']
    .map(key => [key, config.get(key)]));
}

async function activate(context) {
  const executable = vscode.workspace.getConfiguration('gusl').get('serverPath', 'gusllsp');
  const watcher = vscode.workspace.createFileSystemWatcher('**/*.gusl');
  context.subscriptions.push(watcher);
  client = new LanguageClient('gusllsp', 'GUSL', { command: executable, transport: TransportKind.stdio }, {
    documentSelector: [{ language: 'gusl', scheme: 'file' }, { language: 'gusl', scheme: 'untitled' }],
    initializationOptions: options,
    synchronize: { fileEvents: watcher }
  });
  await client.start();
  context.subscriptions.push(vscode.workspace.onDidChangeConfiguration(event => {
    if (event.affectsConfiguration('gusl')) {
      return client.sendNotification('workspace/didChangeConfiguration', { settings: options() });
    }
  }));
}

async function deactivate() {
  if (client) await client.stop();
}

module.exports = { activate, deactivate };
