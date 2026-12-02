import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const directory = dirname(fileURLToPath(import.meta.url));
const source = resolve(directory, '../../../src');
const numbers = resolve(directory, '../../../externals/pasdblstrutils/src');
const work = mkdtempSync(join(tmpdir(), 'gusl-glsl460-'));
const compilerIO = { stdio: ['ignore', 'pipe', 'inherit'], encoding: 'utf8' };
const genericTypes = {
  genFType: ['float', 'vec'], genDType: ['double', 'dvec'], genIType: ['int', 'ivec'],
  genUType: ['uint', 'uvec'], genBType: ['bool', 'bvec']
};
const matrixShapes = ['2', '3', '4', '2x3', '3x2', '2x4', '4x2', '3x4', '4x3'];
const imageCoordinates = {
  '1D': 'int', '2D': 'ivec2', '3D': 'ivec3', Cube: 'ivec3', Buffer: 'int', '2DRect': 'ivec2',
  '1DArray': 'ivec2', '2DArray': 'ivec3', CubeArray: 'ivec3', '2DMS': 'ivec2', '2DMSArray': 'ivec3'
};

function expand(section, name, types) {
  // A texel address includes its image, coordinates, and a sample number for MSAA.
  if (types.includes('texel')) {
    return Object.entries(imageCoordinates).flatMap(([shape, coordinates]) => {
      const address = ['gimage' + shape, coordinates];
      if (shape.includes('MS')) address.push('int');
      return expand(section, name, types.flatMap(type => type === 'texel' ? address : [type]));
    });
  }
  if (types.at(-1)?.startsWith('?')) {
    const optional = types.at(-1) === '?bias' ? 'bias:float' : 'component:int';
    const required = types.slice(0, -1);
    return [...expand(section, name, required), ...expand(section, name, [...required, optional])];
  }

  const bases = types.map(type => type.split(':').at(-1));
  const result = [];
  let widths = [1];
  if (bases.some(type => type in genericTypes)) widths = [1, 2, 3, 4];
  else if (bases.some(type => /^[biu]?vec$/.test(type))) widths = [2, 3, 4];
  const precision = section === '8.6' || (section === '8.7' && bases.includes('vec')) ? ['', 'd'] : [''];
  const shapes = bases.includes('mat') ? matrixShapes : [''];
  let texels = [''];
  if (name.startsWith('imageAtomic')) texels = [{ int: 'i', uint: 'u', float: '' }[types[0]]];
  else if (bases.some(type => /^g(sampler|image|subpass|vec4)/.test(type))) texels = ['', 'i', 'u'];

  for (const width of widths) for (const prefix of precision) {
    for (const shape of shapes) for (const texel of texels) {
      function concrete(type) {
        if (type in genericTypes) {
          const [scalar, vector] = genericTypes[type];
          return width === 1 ? scalar : vector + width;
        }
        if (/^g(sampler|image|subpass|vec4)/.test(type)) return texel + type.slice(1);
        if (type === 'mat') return prefix + 'mat' + shape;
        if (/^mat|^vec[234]/.test(type)) return prefix + type;
        if (type === 'float' && prefix) return 'double';
        if (/^[biu]?vec$/.test(type)) return (type === 'vec' ? prefix : '') + type + width;
        return type;
      }
      result.push(types.map(type => {
        const [first, second] = type.split(':');
        return second ? { type: concrete(second), role: first } : { type: concrete(first) };
      }));
    }
  }
  return result;
}

function stages(section, name, operands) {
  if (name === 'ftransform') return ['vert'];
  if (['8.14', '8.18'].includes(section) || name === 'textureQueryLod' ||
      operands.some(op => op.role === 'bias')) return ['frag'];
  if (['barrier', 'memoryBarrierShared', 'groupMemoryBarrier'].includes(name)) return ['comp'];
  return ['vert', 'frag', 'comp'];
}

function initializer(type) {
  const values = { float: '0.5', double: '0.5LF', int: '1', uint: '1u', bool: 'true' };
  if (type in values) return values[type];
  if (type === 'ivec2[4]') return 'ivec2[4](ivec2(0),ivec2(0),ivec2(0),ivec2(0))';
  let scalar = 'float';
  if (type.startsWith('d')) scalar = 'double';
  else if (type.startsWith('u')) scalar = 'uint';
  else if (type.startsWith('i')) scalar = 'int';
  else if (type.startsWith('b')) scalar = 'bool';
  return type + '(' + values[scalar] + ')';
}

function shader(name, result, operands, stage, profile, native) {
  const globals = [], locals = [], args = [];
  for (const [index, { type, role }] of operands.entries()) {
    const variable = 'p' + index;
    let value = variable;
    if (type.includes('sampler')) {
      globals.push((native ? 'uniform ' : '') + type + ' ' + variable + ';');
    } else if (type.includes('image')) {
      const format = type.startsWith('uimage') ? 'r32ui' : type.startsWith('iimage') ? 'r32i' : 'r32f';
      const declaration = native ? 'layout(' + format + ', binding=0) uniform ' + type : type + ' ' + format;
      globals.push(declaration + ' ' + variable + ';');
    } else if (type.includes('subpass')) {
      const declaration = native ? 'layout(input_attachment_index=0,set=0,binding=0) uniform ' + type : type + '(0,0,0)';
      globals.push(declaration + ' ' + variable + ';');
    } else if (type === 'atomic_uint') {
      globals.push('layout(binding=0,offset=0) uniform atomic_uint ' + variable + ';');
    } else if (role === 'shared') {
      if (stage === 'comp') globals.push('shared ' + type + ' ' + variable + ';');
      else globals.push((native ? 'layout(std430,binding=0) buffer' : 'buffer std430') + ' Dest { ' + type + ' ' + variable + '; };');
    } else if (role === 'input') {
      globals.push((native ? 'layout(location=0) in ' : 'in(0) ') + type + ' ' + variable + ';');
    } else if (role === 'offset' || role === 'component' || type.endsWith('[4]')) {
      value = initializer(type);
    } else {
      locals.push(type + ' ' + variable + '=' + initializer(type) + ';');
    }

    // Ordinary depth lookups take a separate reference in GUSL and a packed coordinate in GLSL.
    const texture = operands[0]?.type ?? '';
    if (!native && index === 1 && texture.endsWith('Shadow') && !texture.includes('CubeArray') &&
        /^(texture|textureOffset|textureLod(Offset)?|textureGrad(Offset)?)$/.test(name)) {
      const coord = texture === 'sampler1DShadow' ? '.x' : /Cube|2DArray/.test(texture) ? '.xyz' : '.xy';
      args.push(value + coord, value + (type === 'vec4' ? '.w' : '.z'));
    } else {
      args.push(value);
    }
  }

  const entry = native ? 'void' : { vert: 'vertex vec4', frag: 'fragment void', comp: 'kernel(1) void' }[stage];
  const header = native ? '#version 460 ' + (profile === 'compatibility' ? profile : 'core') + '\n' : '';
  if (native && stage === 'comp') globals.push('layout(local_size_x=1) in;');
  const body = [...locals, (result === 'void' ? '' : result + ' got=') + name + '(' + args.join(',') + ');'];
  if (stage === 'vert') {
    body.push((native ? 'gl_Position=' : 'return ') + (name === 'ftransform' ? 'got' : 'vec4(0.0)') + ';');
  }
  return header + globals.join(' ') + ' ' + entry + ' main(){' + body.join(' ') + '}';
}

function compile() {
  const signatures = new Set(), cases = [], manifest = [];
  const reference = join(work, 'reference'), generated = join(work, 'generated');
  mkdirSync(reference);
  mkdirSync(generated);
  let section;
  for (const line of readFileSync(join(directory, 'signatures.txt'), 'utf8').split(/\r?\n/)) {
    if (!line || line.startsWith('#')) continue;
    if (line.startsWith('[')) {
      section = line.slice(1, -1);
      continue;
    }
    const [types, names] = line.split(' | ');
    for (const name of names.split(' ')) for (const [result, ...args] of expand(section, name, types.split(' '))) {
      const signature = result.type + ' ' + name + '(' + args.map(op => op.type).join(',') + ')';
      if (signatures.has(signature)) continue;
      signatures.add(signature);
      const legacy = name === 'ftransform' || section === '8.9.5';
      const profile = legacy ? 'compatibility' : section === '8.18' ? 'vulkan' : 'core';
      for (const stage of stages(section, name, args)) {
        const file = name + '-' + signatures.size + '.' + stage;
        cases.push({ file, profile });
        writeFileSync(join(reference, file), shader(name, result.type, args, stage, profile, true));
        manifest.push([profile, file, shader(name, result.type, args, stage, profile, false)].join('\t'));
      }
    }
  }

  if (signatures.size !== 1697 || cases.length !== 4741) {
    throw new Error('Incomplete GLSL 4.60.8 catalogue: ' + signatures.size + ' signatures, ' + cases.length + ' stage cases');
  }
  const input = join(work, 'cases.tsv');
  writeFileSync(input, manifest.join('\n') + '\n');
  execFileSync('fpc', ['-Fu' + source, '-Fu' + numbers, '-Fi' + source, '-FU' + work, '-FE' + work, join(directory, 'coverage.dpr')], compilerIO);
  execFileSync(join(work, 'coverage'), [input, generated], { stdio: 'inherit' });

  const desktop = cases.filter(item => item.profile !== 'vulkan');
  for (const dir of [reference, generated]) {
    for (let start = 0; start < desktop.length; start += 64) {
      const paths = desktop.slice(start, start + 64).map(item => join(dir, item.file));
      execFileSync('glslangValidator', paths, compilerIO);
    }
  }
  for (const { file } of cases.filter(item => item.profile === 'vulkan')) {
    execFileSync('glslangValidator', ['-V', '-o', join(work, 'reference.spv'), join(reference, file)], compilerIO);
    execFileSync('spirv-val', ['--target-env', 'vulkan1.3', join(generated, file)], compilerIO);
  }
  console.log(signatures.size + ' signatures, ' + cases.length + ' stage cases passed');
}

try {
  compile();
} catch (error) {
  if (error.stdout) process.stderr.write(error.stdout);
  console.error(error.message);
  process.exitCode = 1;
} finally {
  rmSync(work, { recursive: true, force: true });
}
