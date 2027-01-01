"""Validate the Markdown catalogue against solc's AST and Lean's environment."""
import argparse
from collections import Counter, defaultdict
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory

if __package__:
    from . import fee_ast, vault_ast
else:
    import fee_ast, vault_ast

HERE = Path(__file__).resolve().parents[1]
ROOT = HERE.parent
KINDS = ('State', 'Step', 'Guard', 'Value', 'Limit', 'Trust', 'Progress')
THEOREM = re.compile(r'[A-Z]\w*\.[a-z]\w*')
BASE = '10db2c1f42933198c5b9d9fdd89fd58b1001a649'


def require(test, message):
    if not test:
        raise SystemExit(message)


def read_rows(directory=HERE / 'catalog'):
    ids = set()
    for file in sorted(directory.glob('*.md')):
        for no, line in enumerate(file.read_text().splitlines(), 1):
            if '|' not in line or line in ('| ID | Kind | Property | Source | Lean |', '|---|---|---|---|---|'):
                continue
            location = f'{file.name} line {no}'
            fields = [s.strip() for s in line.split('|')]
            require(len(fields) == 7 and not fields[0] and not fields[-1], location)
            _, key, kind, claim, refs, lean, _ = fields
            require(re.fullmatch(r'[A-Z]{2,8}-\d{2,3}', key) and key not in ids, location + ': ' + key)
            require(kind in KINDS and claim and refs and lean, key + ': incomplete entry')
            ids.add(key)
            names = lean.split() if lean != '-' else []
            require(all(THEOREM.fullmatch(n) for n in names), key + ': invalid theorem reference')
            yield key, kind, refs.split(), names, file.name, claim


def compiler():
    candidates = [os.environ['SOLC']] if 'SOLC' in os.environ else [
        'solc-0.8.28', str(Path.home() / '.local/share/svm/0.8.28/solc-0.8.28'),
        str(Path.home() / '.svm/0.8.28/solc-0.8.28'), 'solc']
    for candidate in candidates:
        if path := shutil.which(candidate):
            return str(Path(path).resolve())
    raise SystemExit('Set SOLC to the path of a native solc 0.8.28 compiler')


def parse_sources():
    solc = compiler()
    version = subprocess.check_output([solc, '--version'], text=True)
    require('Version: 0.8.28+' in version, 'Use solc 0.8.28')
    paths = sorted(p.relative_to(ROOT) for p in (ROOT / 'src').rglob('*.sol'))
    sources = {str(p): {'content': (ROOT / p).read_text()} for p in paths}
    settings = {'remappings': (ROOT / 'remappings.txt').read_text().splitlines(),
                'outputSelection': {'*': {'': ['ast']}}}
    request = {'language': 'Solidity', 'sources': sources, 'settings': settings}
    result = subprocess.run([solc, '--base-path', '.', '--standard-json'], cwd=ROOT,
                            input=json.dumps(request), stdout=subprocess.PIPE, text=True, check=True)
    output = json.loads(result.stdout)
    errors = [e['formattedMessage'] for e in output.get('errors', []) if e['severity'] == 'error']
    require(not errors, '\n'.join(errors))
    # Include the imported dependencies in the pin, not just the local sources.
    digest = sha256()
    for name in sorted(output['sources']):
        digest.update(name.encode() + b'\0' + sha256((ROOT / name).read_bytes()).digest())
    return paths, output['sources'], digest.hexdigest()


def declarations(paths, sources):
    """Keep overloads and same-named functions in different contracts in the count."""
    refs, writes, groups = defaultdict(list), [], defaultdict(set)
    for path in paths:
        data = (ROOT / path).read_bytes()
        for contract in sources[str(path)]['ast']['nodes']:
            for n in contract.get('nodes', []) + [contract]:
                if n['nodeType'] not in ('ModifierDefinition', 'FunctionDefinition') or not n.get('body'):
                    continue
                name = n['name'] or n['kind']
                ref = path.stem + '.' + name
                start, size, _ = map(int, n['src'].split(':'))
                line = data[:start].count(b'\n') + 1
                refs[ref].append(line)
                if n['nodeType'] == 'ModifierDefinition':
                    continue
                if n['visibility'] in ('external', 'public') and n['stateMutability'] not in ('view', 'pure'):
                    writes.append((ref, line))
                body = re.sub(rb'\s+', b'', data[start:start+size])
                mods = {m['modifierName']['name'] for m in n['modifiers']}
                if name == 'constructor' and body.endswith(b'{_disableInitializers();}'):
                    groups['@locked'].add(ref)
                if name == 'initialize' and 'initializer' in mods:
                    groups['@initializer'].add(ref)
                if name == '_authorizeUpgrade' and 'onlyOwner' in mods:
                    groups['@upgrade'].add(ref)
    return refs, writes, groups


def expand(items, groups):
    for item in items:
        if item in groups:
            yield from sorted(groups[item])
        else:
            stem, dot, names = item.partition('.')
            require(dot, 'Bad reference: ' + item)
            for name in names.split(','):
                yield stem + '.' + name


def proof_locations():
    # Convention: one Cyber.<namespace> per file, exported theorems start in column one.
    locations = {}
    for file in sorted((HERE / 'Cyber').glob('*.lean')):
        ns = None
        for no, line in enumerate(file.read_text().splitlines(), 1):
            if m := re.match(r'^namespace Cyber\.(\w+)', line):
                ns = m[1]
            if m := re.match(r'^theorem (\w+)', line):
                name = f'{ns}.{m[1]}'
                require(ns and name not in locations, f'Invalid theorem declaration at {file}:{no}')
                locations[name] = (file.relative_to(HERE), no)
    return locations


def check_proofs(theorems):
    require(theorems, 'No theorems registered')
    subprocess.run(['lake', 'build', 'Cyber'], cwd=HERE, check=True)
    with TemporaryDirectory() as temp:
        file = Path(temp) / 'Check.lean'
        file.write_text('import Cyber\nimport Lean\nopen Lean\nrun_cmd do\n'
                        '  let env ← getEnv\n'
                        '  for name in [' + ', '.join('`Cyber.' + t for t in sorted(theorems)) + '] do\n'
                        '    unless (env.find? name).any (fun c => c matches .thmInfo _) do\n'
                        '      throwError "Expected theorem {name}"\n'
                        '    for ax in ← collectAxioms name do\n'
                        '      unless [`propext, `Quot.sound, `Classical.choice].contains ax do\n'
                        '        throwError "{name} relies on {ax}"\n')
        subprocess.run(['lake', 'env', 'lean', str(file)], cwd=HERE, check=True)
    print('Checked', len(theorems), 'distinct linked Lean theorems and their axiom dependencies.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--index', action='store_true', help='Rebuild the source index after a manual review')
    parser.add_argument('--locate', metavar='ID', help='Show Solidity and Lean locations for a rule')
    parser.add_argument('--coverage-only', action='store_true', help='Skip Lean')
    opts = parser.parse_args()
    paths, sources, pin = parse_sources()
    require(fee_ast.TARGET.read_text() == fee_ast.render(sources),
            'PaymentFee.lean differs from computeFee. Review the AST and regenerate the term.')
    require(vault_ast.TARGET.read_text() == vault_ast.render(sources),
            'VaultMath.lean differs from ProportionalVaultMath. Review the AST and regenerate the terms.')
    print('Matched the extracted computeFee, balance and reduce programs against the compiler AST.')
    require(len({p.stem for p in paths}) == len(paths), 'Use unique source stems')
    refs, writes, groups = declarations(paths, sources)
    rows = list(read_rows())
    mapped = defaultdict(list)
    chapters = defaultdict(set)
    kinds = Counter()
    linked = Counter()
    theorems = set()
    for key, kind, items, proofs, chapter, claim in rows:
        for ref in expand(items, groups):
            require(ref in refs, key + ': unknown function or modifier ' + ref)
            mapped[ref].append(key)
            chapters[ref.split('.')[0]].add(chapter)
        kinds[kind] += 1
        if proofs:
            linked[kind] += 1
        theorems.update(proofs)
    missing = sorted({ref for ref, _ in writes if not mapped[ref]})
    print(f'{len(rows)} entries, {sum(linked.values())} with model evidence. By kind (entries / linked):')
    for kind in KINDS:
        print(f'  {kind}: {kinds[kind]} / {linked[kind]}')
    print(f'{len(paths)} files, {len(writes)} write declarations, {len(missing)} unreferenced names.')
    counts = Counter(ref.split('.')[0] for ref, _ in writes)
    index = ['# Source coverage', '', f'Base revision [{BASE[:10]}](https://github.com/MetaLex-Tech/cybercorps-contracts/tree/{BASE}/src).',
             f'The SHA-256 digest of the sorted compiler inputs is `{pin}`.', '',
             'The count includes constructors, overloads and public library functions declared here. '
             'It excludes inherited functions from dependencies. A chapter reference identifies a rule to review, '
             'without asserting that the entire function or file is verified.', '',
             '| Solidity source | Write declarations | Catalogue chapters or scope |',
             '|---|---:|---|']
    for path in paths:
        stem = path.stem
        scope = ', '.join(f'[{Path(c).stem}](catalog/{c})' for c in sorted(chapters[stem]))
        if not scope:
            if stem == 'IssuanceManagerWithMigration':
                scope = 'Commented out'
            elif stem in ('CyberCorpConstants', 'FeeTypes'):
                scope = 'Data definitions'
            elif not any(r.startswith(stem + '.') for r in refs):
                scope = 'Interface'
            else:
                missing.append(stem)
        index.append(f'| [{stem}](../{path}) | {counts[stem]} | {scope} |')
    require(not missing, 'Missing references: ' + ' '.join(missing))
    content = '\n'.join(index) + '\n'
    by_stem = {p.stem: p for p in paths}
    locations = proof_locations()
    require(set(locations) == theorems,
            'Check the catalogue links and theorem declarations: ' + str(set(locations) ^ theorems))
    state = ['# State invariants', '',
             'Generated from the [catalogue](README.md). Each proof link covers the model described in '
             'the [model guide](README.md#models-and-assumptions). The theorem may address only part of a row. '
             'The source links point to function declarations. They do not certify the implementation.', '',
             '| Rule | Claim and scope | Solidity | Lean |', '|---|---|---|---|']
    for key, kind, items, proofs, chapter, claim in rows:
        if kind != 'State' and key != opts.locate:
            continue
        solidity = []
        for ref in expand(items, groups):
            stem, _, name = ref.partition('.')
            for line in refs[ref]:
                solidity.append(f'[{name}](../{by_stem[stem]}#L{line})')
                if key == opts.locate:
                    print(f'{key} {ref} {by_stem[stem]}:{line}')
        evidence = []
        for t in proofs:
            file, line = locations[t]
            evidence.append(f'[{t}]({file}#L{line})')
            if key == opts.locate:
                print(f'{key} Cyber.{t} formal/{file}:{line}')
        if kind == 'State':
            state.append(f'| [{key}](catalog/{chapter}) | {claim} | {", ".join(solidity)} | '
                         f'{", ".join(evidence) or "Open"} |')
    require(not opts.locate or any(key == opts.locate for key, *_ in rows), 'Unknown rule ID')
    for name, text in [('sources.md', content), ('state.md', '\n'.join(state) + '\n')]:
        target = HERE / name
        if opts.index:
            target.write_text(text)
        require(target.exists() and target.read_text() == text,
                f'{name} changed. Review the sources and catalogue before rebuilding the index.')
    if not opts.coverage_only:
        check_proofs(theorems)


if __name__ == '__main__':
    main()
