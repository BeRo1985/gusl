// Regenerate the compiler tables from matching SPIRV-Headers and Vulkan-Headers releases.
// Usage: node tools/spirv-registry/generate.mjs spirv.core.grammar.json vk.xml validusage.json
import { readFileSync, writeFileSync } from 'node:fs';

const [grammarPath, registryPath, usagePath] = process.argv.slice(2);
const grammar = JSON.parse(readFileSync(grammarPath, 'utf8'));
const registry = readFileSync(registryPath, 'utf8');
const { validation: usage, 'version info': version } = JSON.parse(readFileSync(usagePath, 'utf8'));
const enabled = new Map(Array.from(registry.matchAll(/<spirvcapability name="([^"]+)">([\s\S]*?)<\/spirvcapability>/g),
  match => [match[1], match[2].includes('<enable version="VK_VERSION_1_0"')]));
const extensions = new Set(Array.from(registry.matchAll(/<spirvextension name="([^"]+)"/g), match => match[1]));
if (!enabled.has('Shader') || !extensions.has('SPV_KHR_ray_query')) throw new Error('Invalid Vulkan registry');

const kinds = new Map(grammar.operand_kinds.map(kind => [kind.kind, kind]));
const capKind = kinds.get('Capability');
for (const cap of capKind.enumerants) {
  const names = [cap.enumerant, ...(cap.aliases || [])];
  const available = names.find(name => enabled.has(name));
  if (available) for (const name of names) enabled.set(name, enabled.get(available));
}
const available = item => (!item.capabilities || item.capabilities.some(name => enabled.has(name))) &&
  (!item.extensions || item.extensions.some(name => extensions.has(name)) || (item.version && item.version !== 'None'));
const quote = value => "'" + String(value).replaceAll("'", "''") + "'";
const fields = item => ({
  Capabilities: (item.capabilities || []).filter(name => enabled.has(name)).join(','),
  Extensions: (item.extensions || []).filter(name => extensions.has(name)).join(','),
  Version: !item.version || item.version === 'None' ? 0 : Number(item.version.replace('.', '')),
});
const expandable = new Set(grammar.operand_kinds.filter(kind => kind.enumerants?.some(e => e.parameters?.length)).map(kind => kind.kind));
const parts = operands => (operands || []).map(o =>
  (o.kind === 'IdRef' && /(?:^| )Types?(?:,|$)/i.test(o.name || '') ? 'IdType' : o.kind) + (o.quantifier || '')).join(',');
const shape = operands => (operands || []).map(o => {
  const kind = kinds.get(o.kind);
  const c = { IdResultType: 'T', IdResult: 'R', LiteralString: 'S' }[o.kind] ||
    (kind.category === 'Id' ? 'I' : kind.category === 'Composite' ? 'X' : 'L');
  return c + (o.quantifier || '');
}).join('');
const operations = [];
for (const op of grammar.instructions.filter(available)) {
  for (const name of [op.opname, ...(op.aliases || [])]) {
    operations.push({ Name: name, Code: op.opcode, Group: op.class, Operands: parts(op.operands), Shape: shape(op.operands),
      ExtendedOperands: (op.operands || []).some(o => expandable.has(o.kind)), ...fields(op) });
  }
}
const enumerants = [];
for (const kind of grammar.operand_kinds) {
  for (const e of (kind.enumerants || []).filter(available)) {
    if (kind.kind === 'Capability' && !enabled.has(e.enumerant)) continue;
    for (const name of [e.enumerant, ...(e.aliases || [])]) {
      enumerants.push({ Name: name, Code: Number(e.value), Group: kind.kind, Operands: parts(e.parameters),
        Baseline: enabled.get(e.enumerant) === true && kind.kind === 'Capability', ...fields(e) });
    }
  }
}
const table = (name, type, rows) => 'const ' + name + ':array[0..' + (rows.length-1) + '] of ' + type + '=(\n' +
  rows.map(row => '       (' + Object.entries(row).map(([field,value]) => field + ':' + (typeof value === 'string' ? quote(value) : value)).join(';') + ')').join(',\n') + '\n      );\n';
operations.sort((left, right) => left.Code - right.Code);
// The stage bits follow TGUSLStage, excluding None. Only unconditional interface rules
// enter the table. Device-feature, pipeline and per-primitive conditions have separate checks.
const stages = ['GLCompute', 'Vertex', 'Fragment', 'TaskEXT', 'MeshEXT', 'RayGenerationKHR',
  'IntersectionKHR', 'AnyHitKHR', 'ClosestHitKHR', 'MissKHR', 'CallableKHR'];
const stageMask = text => stages.reduce((mask, name, index) => mask | (text.split(/\W+/).includes(name) ? 1 << index : 0), 0);
const allStages = (1 << stages.length) - 1;
const builtinRules = [];
for (const item of kinds.get('BuiltIn').enumerants.filter(available)) {
  const name = [item.enumerant, ...(item.aliases || [])].find(key => usage[key]);
  if (!name) continue;
  const texts = usage[name].core.map(rule => rule.text.replace(/<[^>]+>/g, ''));
  let permitted = allStages;
  let input = 0, output = 0, uniform = 0;
  for (const text of texts) {
    const models = text.match(/^The \w+ decoration must be used only within the (.+?) Execution Model/i);
    if (models) permitted &= stageMask(models[1]);
    const storage = text.match(/^The variable decorated with \w+(?: within the (.+?) Execution Model)? must be declared using the (.+?) Storage Class/i);
    if (!storage) continue;
    const mask = storage[1] ? stageMask(storage[1]) : allStages;
    if (/\bInput\b/.test(storage[2])) input |= mask;
    if (/\bOutput\b/.test(storage[2])) output |= mask;
    if (storage[2] === 'UniformConstant') uniform |= mask;
  }
  if (name === 'WorkgroupSize') input |= 1; // TileShadingRateQCOM uses an input variable.
  builtinRules.push({Code: Number(item.value), Inputs: input & permitted, Outputs: output & permitted, Uniforms: uniform & permitted});
}
const readme = '// Derived from the Khronos SPIR-V grammar and Vulkan ' + version['api version'] +
  ' registry. See tools/spirv-registry/LICENSE.txt.\n';
const groupList = (name, groups) => 'const ' + name + '=' + quote(',' + [...groups].join(',') + ',') + ';\n';
const output = new URL('../../src/GUSL.SPIRV.Registry.inc', import.meta.url);
writeFileSync(output, readme + groupList('GUSLRegistryBitGroups', grammar.operand_kinds.filter(k => k.category === 'BitEnum').map(k => k.kind)) +
  groupList('GUSLRegistryExtendedGroups', expandable) + table('GUSLRegistryOps','TGUSLRegistryOp',operations) + '\n' +
  table('GUSLRegistryEnums','TGUSLRegistryEnum',enumerants) + '\n' +
  table('GUSLRegistryBuiltins','TGUSLRegistryBuiltin',builtinRules));
console.log(operations.length + ' instruction names, ' + enumerants.length + ' operand names');
