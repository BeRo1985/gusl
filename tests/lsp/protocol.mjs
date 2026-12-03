import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { readFile, mkdtemp, copyFile, mkdir, rename, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const directory = await mkdtemp(path.join(tmpdir(), 'GUSL shader ü '));
const server = spawn(process.argv[2] || 'gusllsp', [], { stdio: ['pipe', 'pipe', 'inherit'] });
const exited = once(server, 'exit');
const deadline = setTimeout(() => server.kill(), 20000);
const pending = new Map();
const diagnostics = new Map();
let buffer = Buffer.alloc(0);
let nextId = 0;
server.stdout.on('data', chunk => {
  buffer = Buffer.concat([buffer, chunk]);
  for (;;) {
    const end = buffer.indexOf('\r\n\r\n');
    if (end < 0) return;
    const length = Number(/Content-Length:\s*(\d+)/i.exec(buffer.toString('ascii', 0, end))[1]);
    if (buffer.length < end + 4 + length) return;
    const message = JSON.parse(buffer.toString('utf8', end + 4, end + 4 + length));
    buffer = buffer.subarray(end + 4 + length);
    if (message.method === 'textDocument/publishDiagnostics') {
      diagnostics.set(message.params.uri, message.params);
    } else {
      const promise = pending.get(message.id);
      assert.ok(promise, JSON.stringify(message));
      pending.delete(message.id);
      if (message.error) promise.reject(new Error(message.error.message));
      else promise.resolve(message.result);
    }
  }
});
server.on('exit', () => {
  for (const promise of pending.values()) promise.reject(new Error('Server exited'));
});
function send(message) {
  const body = Buffer.from(JSON.stringify({ jsonrpc: '2.0', ...message }));
  server.stdin.write(Buffer.concat([Buffer.from('Content-Length: ' + body.length + '\r\n\r\n'), body]));
}
function request(method, params) {
  const id = ++nextId;
  return new Promise((resolve, reject) => {
    pending.set(id, { resolve, reject });
    send({ id, method, params });
  });
}
function notify(method, params) { send({ method, params }); }
function open(uri, text) {
  notify('textDocument/didOpen', { textDocument: { uri, languageId: 'gusl', version: 1, text } });
}
function change(uri, version, text) {
  notify('textDocument/didChange', { textDocument: { uri, version }, contentChanges: [{ text }] });
}
function query(method, uri, line = 0, character = 0) {
  return request('textDocument/' + method, { textDocument: { uri }, position: { line, character } });
}
try {
  const shaderName = 'triangle.mesh.gusl';
  const moduleName = 'surface.gusl';
  for (const name of [shaderName, moduleName]) {
    await copyFile(new URL('../graphics/' + name, import.meta.url), path.join(directory, name));
  }
  const uri = pathToFileURL(path.join(directory, shaderName)).href;
  const library = pathToFileURL(path.join(directory, moduleName)).href;
  const source = (await readFile(path.join(directory, shaderName), 'utf8'))
    .replace('  vertices[i].objectID', '  /* 🌈 */ vertices[i].objectID').replaceAll('\n', '\r\n');
  const surface = await readFile(path.join(directory, moduleName), 'utf8');
  const lines = source.split('\r\n');
  const line = lines.findIndex(value => value.includes('.objectID'));
  const column = lines[line].indexOf('objectID');

  const initialized = await request('initialize', {
    rootUri: pathToFileURL(directory).href, capabilities: {},
    initializationOptions: { target: 'auto', capabilities: null }
  });
  assert.equal(initialized.capabilities.positionEncoding, 'utf-16');
  notify('initialized', {});
  open(uri, source);
  const target = await query('definition', uri, line, column + 2);
  assert.equal(decodeURI(target.uri), decodeURI(library));
  assert.deepEqual(target.range.start, { line: 2, character: 12 });
  assert.deepEqual(diagnostics.get(uri).diagnostics, []);
  const hover = await query('hover', uri, line, column + 1);
  assert.match(hover.contents.value, /uint Surface\.objectID/);
  assert.equal(hover.range.start.character, column);

  open(library, surface);
  const symbols = await query('documentSymbol', library);
  assert.ok(symbols.some(symbol => symbol.name === 'objectID' && symbol.containerName === 'Surface'));
  assert.deepEqual(diagnostics.get(library).diagnostics, []);
  change(uri, 2, source.replace('.objectID', '.'));
  const fields = await query('completion', uri, line, column);
  assert.deepEqual(fields.map(field => field.label).sort(), ['color', 'objectID']);
  assert.ok(diagnostics.get(uri).diagnostics.length);
  change(uri, 3, source);
  change(library, 2, surface.replace('objectID', 'materialID'));
  await query('documentSymbol', uri);
  assert.match(diagnostics.get(uri).diagnostics[0].message, /objectID/);
  notify('textDocument/didClose', { textDocument: { uri: library } });
  await query('documentSymbol', uri);
  assert.deepEqual(diagnostics.get(uri).diagnostics, []);

  notify('workspace/didChangeConfiguration', { settings: { gusl: { profiles: [
    { pattern: '*.mesh.gusl', capabilities: [] }
  ] } } });
  await query('documentSymbol', uri);
  assert.match(diagnostics.get(uri).diagnostics[0].message, /mesh/i);
  notify('workspace/didChangeConfiguration', { settings: { gusl: {} } });
  const global = await query('completion', uri, line, 0);
  assert.ok(global.some(item => item.label === 'localIndex'));
  for (const label of ['globalID', 'localID', 'groupID', 'subgroupID']) {
    assert.ok(global.some(item => item.label === label), label);
    assert.ok(!global.some(item => item.label === label.slice(0, -2) + 'Id'));
  }
  assert.ok(global.some(item => item.label === 'import'));
  assert.ok(global.some(item => item.label === 'vec3'));
  for (const label of ['texture2D', 'usamplerCubeArray', 'texture2DArrayShadow', 'image3D', 'texelFetch',
    'imageLoad', 'sampleLod', 'sampleGrad', 'dFdx', 'discard', 'switch', 'std430', 'rgba32ui',
    'texture2DRectShadow', 'column_major', 'row_major', 'offset', 'align',
    'param', 'color', 'spirv_type', 'spirv_decorate', 'spirv_storage_class', 'spirv_execution_mode', 'spirv_by_reference',
    'spirv_literal', 'spirv_id', 'spirv_instruction', 'OpGroupNonUniformPartitionEXT', 'OpReadClockKHR', 'subgroupPartition', 'deviceClock',
    'launchID', 'primitiveIndices', 'rayFlagsSkipAABBs', 'hitGenerated']) {
    assert.ok(global.some(item => item.label === label), label);
  }
  assert.deepEqual(diagnostics.get(uri).diagnostics, []);

  // Move an import out of the shader directory and resolve it through the workspace profile.
  await mkdir(path.join(directory, 'modules'));
  await rename(path.join(directory, moduleName), path.join(directory, 'modules', moduleName));
  notify('workspace/didChangeWatchedFiles', { changes: [{ uri: library, type: 3 }] });
  await query('documentSymbol', uri);
  assert.match(diagnostics.get(uri).diagnostics[0].message, /surface/);
  notify('workspace/didChangeConfiguration', { settings: { modulePaths: ['modules'] } });
  const moved = await query('definition', uri, line, column);
  assert.equal(decodeURI(moved.uri), decodeURI(pathToFileURL(path.join(directory, 'modules', moduleName)).href));
  assert.deepEqual(diagnostics.get(uri).diagnostics, []);

  // A new, syntactically incomplete buffer has never had a last-good snapshot.
  const cold = pathToFileURL(path.join(directory, 'cold.mesh.gusl')).href;
  open(cold, source.replace('.objectID', '.'));
  assert.deepEqual((await query('completion', cold, line, column)).map(item => item.label).sort(), ['color', 'objectID']);
  notify('textDocument/didClose', { textDocument: { uri: cold } });
  notify('workspace/didChangeConfiguration', { settings: { modulePaths: ['modules'], target: 'glsl', glslVersion: 140 } });
  await query('documentSymbol', uri);
  assert.match(diagnostics.get(uri).diagnostics[0].message, /GLSL|OpenGL/i);
  notify('workspace/didChangeConfiguration', { settings: { modulePaths: ['modules'], target: 'spirv', spirvVersion: '1.0' } });
  await query('documentSymbol', uri);
  assert.match(diagnostics.get(uri).diagnostics[0].message, /SPIR-V 1\.4/);
  notify('workspace/didChangeConfiguration', { settings: { modulePaths: ['modules'], target: 'spirv', spirvVersion: '1.6' } });
  await query('documentSymbol', uri);
  assert.deepEqual(diagnostics.get(uri).diagnostics, []);

  const compute = pathToFileURL(path.join(directory, 'scope.gusl')).href;
  open(compute, 'kernel(1) void main() {\n  auto value = 2u;\n  { float inner = 1.0; }\n  uint next = value;\n}');
  notify('workspace/didChangeConfiguration', { settings: {} });
  assert.equal((await query('hover', compute, 3, 15)).contents.value, 'uint value');
  assert.equal((await query('definition', compute, 3, 15)).range.start.line, 1);
  assert.ok(!(await query('completion', compute, 3, 0)).some(item => item.label === 'inner'));
  change(compute, 2, 'kernel(1) void main() {\n missingOne();\n missingTwo();\n}');
  await query('documentSymbol', compute);
  assert.deepEqual(diagnostics.get(compute).diagnostics.map(item => item.range.start.line), [1, 2]);
  change(compute, 3, 'kernel(1) void main() {\n float x = ;\n float y = ;\n}');
  await query('documentSymbol', compute);
  assert.deepEqual(diagnostics.get(compute).diagnostics.map(item => item.range.start.line), [1, 2]);
  change(compute, 4, 'buffer_reference(align=4) uint Words;\npush Words data;\nkernel(1) void main(){data[0]=load<uint>(uvec2(data));}');
  assert.equal((await query('definition', compute, 1, 7)).range.start.line, 0);
  assert.match((await query('hover', compute, 1, 7)).contents.value, /buffer_reference\(align=4\) uint Words/);
  assert.deepEqual(diagnostics.get(compute).diagnostics, []);
  const memberLine = 'kernel(1) void main(){nodes[0].material=load<Node>(uvec2(nodes)).material;}';
  change(compute, 5, 'struct Node {uint material;};\nbuffer_reference(align=4) Node Nodes;\npush Nodes nodes;\n' + memberLine);
  for (const column of [memberLine.indexOf('material'), memberLine.lastIndexOf('material')]) {
    assert.match((await query('hover', compute, 3, column + 1)).contents.value, /uint Node\.material/);
  }
  assert.deepEqual(diagnostics.get(compute).diagnostics, []);
  const block = await readFile(new URL('../graphics/block-layout.comp.gusl', import.meta.url), 'utf8');
  change(compute, 6, 'float square(float);\nfloat square(float x){return x*x;}\n' + block);
  const blockSymbols = await query('documentSymbol', compute);
  assert.ok(blockSymbols.some(symbol => symbol.name === 'basis' && symbol.containerName === 'Result'));
  const shaderLines = ('\n\n' + block).split('\n');
  const writeLine = shaderLines.findIndex(value => value.includes('target.basis ='));
  const fieldColumn = shaderLines[writeLine].indexOf('basis') + 1;
  assert.match((await query('hover', compute, writeLine, fieldColumn)).contents.value, /mat2x3 Result\.basis/);
  assert.deepEqual(diagnostics.get(compute).diagnostics, []);
  const arrayLine = 'kernel(1) void main(){data.cells[0][1].value=3u;}';
  change(compute, 7, 'struct Cell {uint value;};\nbuffer Block {Cell cells[][2];} data;\n' + arrayLine);
  assert.match((await query('hover', compute, 2, arrayLine.indexOf('value') + 1)).contents.value, /uint Cell\.value/);
  assert.deepEqual(diagnostics.get(compute).diagnostics, []);
  const instanceLine = 'kernel(1) void main(){values[0]=Scene.basis[0].x;}';
  change(compute, 8, 'uniform std140 {mat3 basis;} Scene;\nbuffer Values {float values[];};\n' + instanceLine);
  assert.equal((await query('definition', compute, 2, instanceLine.indexOf('values') + 1)).range.start.line, 1);
  assert.match((await query('hover', compute, 2, instanceLine.indexOf('basis') + 1)).contents.value, /mat3 Scene\.basis/);
  assert.ok((await query('completion', compute, 2, instanceLine.indexOf('values'))).some(item => item.label === 'values'));
  assert.deepEqual(diagnostics.get(compute).diagnostics, []);
  const tableLine = 'kernel(1) void main(){tables[0][1].tail[0]=1u;}';
  change(compute, 9, 'layout(row_major) buffer;\nbuffer Table {uint tail[];} tables[2][3];\n' + tableLine);
  const tailColumn = tableLine.indexOf('tail');
  assert.equal((await query('definition', compute, 2, tailColumn + 1)).range.start.line, 1);
  assert.match((await query('hover', compute, 2, tailColumn + 1)).contents.value, /uint Table\.tail/);
  assert.ok((await query('completion', compute, 2, tailColumn)).some(item => item.label === 'tail'));
  assert.deepEqual(diagnostics.get(compute).diagnostics, []);
  // Completions and inferred hovers use the type rules of the selected backend.
  notify('workspace/didChangeConfiguration', { settings: { target: 'glsl', glslVersion: 460 } });
  const shader = [
    'struct Params { float bias; };',
    'uniform Params params;',
    'uniform(0,1) std140 Gain { float gain; } blockGain;',
    'uniform float gain;',
    'fragment void main() {',
    '  int i = 1; float f = i; double d = f;',
    '  mat2x3 m = mat2x3(1); auto column = m[0];',
    '  auto same = column == vec3(f); auto mask = equal(column,vec3(f));',
    '  if (same && all(mask)) fragDepth = gain + blockGain.gain + params.bias;',
    '}'
  ];
  change(compute, 10, shader.join('\n'));
  const completions = await query('completion', compute, 5, 0);
  assert.match(completions.find(item => item.label === 'mat2x3').detail, /2 columns of 3 components/);
  assert.match(completions.find(item => item.label === 'equal').detail, /Boolean vector/);
  assert.deepEqual(diagnostics.get(compute).diagnostics, []);
  for (const [line, name, type] of [[7, 'column', 'vec3'], [8, 'same', 'bool'], [8, 'mask', 'bvec3']]) {
    const hover = await query('hover', compute, line, shader[line].indexOf(name) + 1);
    assert.equal(hover.contents.value, type + ' ' + name);
  }
  change(compute, 11, 'param color vec3 tint=vec3(1) in 0..1;\nparam vec3 axis;\nkernel(1) void main(){vec3 x=tint+axis;}');
  assert.match((await query('hover', compute, 0, 18)).contents.value, /param color vec3 tint/);
  assert.match((await query('hover', compute, 1, 13)).contents.value, /param vec3 axis/);
  assert.deepEqual(diagnostics.get(compute).diagnostics, []);

  // An unsaved library supplies both the fragment output and its editable parameter.
  const controls = pathToFileURL(path.join(directory, 'controls.gusl')).href;
  const layer = pathToFileURL(path.join(directory, 'layer.frag.gusl')).href;
  const layerBody = 'fragment void main(){pixel=vec4(tint,1);}';
  open(controls, 'param color vec3 tint;\nout(0) vec4 pixel;');
  open(layer, 'import controls;\n' + layerBody);
  for (const storage of [{}, { paramsAsPushConstants: true }, { autoParamPushLimit: 12 }, { autoParamPushLimit: 11 }]) {
    notify('workspace/didChangeConfiguration', { settings: { target: 'glsl', ...storage } });
    for (const [name, declarationLine] of [['tint', 0], ['pixel', 1]]) {
      const location = await query('definition', layer, 1, layerBody.indexOf(name) + 1);
      assert.equal(decodeURI(location.uri), decodeURI(controls));
      assert.equal(location.range.start.line, declarationLine);
    }
    assert.ok((await query('completion', layer, 1, 0)).some(item => item.label === 'tint'));
    assert.deepEqual(diagnostics.get(layer).diagnostics, []);
  }
  change(controls, 2, 'param color vec2 tint;\nout(0) vec4 pixel;');
  await query('documentSymbol', layer);
  assert.match(diagnostics.get(controls).diagnostics[0].message, /color parameter/);
  notify('textDocument/didClose', { textDocument: { uri: layer } });
  notify('textDocument/didClose', { textDocument: { uri: controls } });

  const intrinsic = pathToFileURL(path.join(directory, 'intrinsics.comp.gusl')).href;
  notify('workspace/didChangeConfiguration', { settings: { target: 'spirv' } });
  open(intrinsic, 'spirv_instruction(OpCompositeExtract) uint lane(uvec2 v,spirv_literal uint i);\nkernel(1) void main(){uint n=lane(uvec2(0),0u); }');
  const opcodes = await query('completion', intrinsic, 0, 'spirv_instruction('.length);
  assert.ok(opcodes.some(item => item.label === 'OpCompositeExtract'));
  assert.ok(!opcodes.some(item => item.label === 'OpTypeRayQueryKHR'));
  assert.match((await query('hover', intrinsic, 1, 30)).contents.value, /spirv_instruction\(OpCompositeExtract\)/);
  assert.deepEqual(diagnostics.get(intrinsic).diagnostics, []);
  await request('shutdown', null);
  notify('exit');
  server.stdin.end();
  assert.equal((await exited)[0], 0);
  console.log('Passed GUSL editor protocol tests');
} finally {
  clearTimeout(deadline);
  server.kill();
  await rm(directory, { recursive: true, force: true });
}
