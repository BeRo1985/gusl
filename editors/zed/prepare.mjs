import { execFileSync } from 'node:child_process';
import { cpSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const source = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(source, '../..');
const output = path.join(root, 'build/zed');
const grammar = path.join(root, 'build/tree-sitter-gusl');

function run(command, args) {
  try {
    execFileSync(command, args, { cwd: grammar, stdio: 'inherit' });
  } catch (error) {
    if (error.code === 'ENOENT') {
      console.error('Could not find ' + command + ' on PATH.');
      process.exit(1);
    }
    throw error;
  }
}

mkdirSync(grammar, { recursive: true });
for (const name of ['grammar.js', 'tree-sitter.json']) {
  cpSync(path.join(source, '../tree-sitter-gusl', name), path.join(grammar, name));
}
cpSync(path.join(root, 'LICENSE'), path.join(grammar, 'LICENSE'));
run('tree-sitter', ['generate', '--abi', '14']);

// Exercise the same declarations, named arguments and expressions that the compiler tests use.
for (const suite of ['graphics', 'glsl', 'raytracing']) {
  const fixtures = path.join(root, 'tests', suite);
  const shaders = readdirSync(fixtures).filter(name => name.endsWith('.gusl'));
  run('tree-sitter', ['parse', '--quiet', ...shaders.map(name => path.join(fixtures, name))]);
}
for (const name of ['highlights', 'brackets', 'outline', 'indents']) {
  run('tree-sitter', ['query', '--quiet', path.join(source, 'languages/gusl', name + '.scm'),
    path.join(root, 'tests/graphics/triangle.mesh.gusl')]);
}

// Zed fetches a Git revision even for a local development grammar. Give the
// generated parser its own repository in the build directory.
run('git', ['init', '--quiet']);
run('git', ['add', '--', 'src', 'grammar.js', 'tree-sitter.json', 'LICENSE']);
const changes = execFileSync('git', ['diff', '--cached', '--name-only'], { cwd: grammar });
if (changes.length) {
  run('git', ['-c', 'user.name=GUSL build', '-c', 'user.email=build@localhost',
    '-c', 'commit.gpgSign=false', 'commit', '--quiet', '-m', 'Build GUSL editor grammar']);
}
const revision = execFileSync('git', ['rev-parse', 'HEAD'], { cwd: grammar, encoding: 'utf8' }).trim();

mkdirSync(output, { recursive: true });
for (const name of ['Cargo.toml', 'src', 'languages']) {
  cpSync(path.join(source, name), path.join(output, name), { recursive: true });
}
const manifest = readFileSync(path.join(source, 'extension.toml.in'), 'utf8')
  .replace('@GRAMMAR_REPOSITORY@', pathToFileURL(grammar).href).replace('@GRAMMAR_REVISION@', revision);
writeFileSync(path.join(output, 'extension.toml'), manifest);
console.log('In Zed, choose Install Dev Extension and select ' + output);
