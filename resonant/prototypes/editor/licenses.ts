import { join } from 'node:path';

function gh(...args: string[]) {
  const result = Bun.spawnSync(['gh', 'api', ...args], { stderr: 'pipe' });
  if (result.exitCode !== 0) throw Error(result.stderr.toString());
  return result.stdout.toString();
}

interface Pins {
  pins: { location: string; state: { revision: string; version?: string } }[];
}

const raw = ['-H', 'Accept: application/vnd.github.raw+json'];
const kind = (text: string) => {
  if (/Apache License\s+Version 2\.0/i.test(text)) return 'Apache-2.0';
  if (/BSD 3-Clause License|Neither the name of/i.test(text)) return 'BSD-3-Clause';
  if (/Redistribution and use in source and binary forms/i.test(text)) return 'BSD-2-Clause';
  if (/Permission is hereby granted, free of charge/i.test(text)) return 'MIT';
  if (/public domain|unlicense/i.test(text)) return 'Unlicense/public domain';
  if (/GNU GENERAL PUBLIC LICENSE/i.test(text)) return 'GPL (read terms)';
  return 'read terms';
};

const framework = 'CodeLanguages-Container/CodeLanguages-Container.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved';
const requested = process.argv[2];
if (requested && !['codeedit', 'textkit'].includes(requested)) throw Error(`Unknown package: ${requested}`);
const groups = await Promise.all((requested ? [requested] : ['codeedit', 'textkit']).map(async group => {
  const file = Bun.file(join(import.meta.dir, group, 'Package.resolved'));
  const data: Pins = await file.json();
  return { group, pins: data.pins };
}));
if (groups.some(({ group }) => group === 'codeedit')) {
  const ide: Pins = JSON.parse(gh(`repos/CodeEditApp/CodeEditLanguages/contents/${framework}?ref=0.1.20`, ...raw));
  const lint: Pins = JSON.parse(gh('repos/realm/SwiftLint/contents/Package.resolved?ref=0.65.0', ...raw));
  groups.push({ group: 'CodeEdit XCFramework', pins: ide.pins }, { group: 'SwiftLint build tool', pins: lint.pins });
}
for (const { group, pins } of groups) {
  for (const { location, state: { revision, version } } of pins) {
    const repo = new URL(location).pathname.slice(1).replace(/\.git$/, '');
    const files = gh(`repos/${repo}/git/trees/${revision}`, '--jq', '.tree[] | select(.type == "blob") | .path').split('\n');
    const names = files.filter(file => /^(licen[sc]e|copying|notice)([._-]|$)/i.test(file));
    if (names.length === 0) console.log([group, repo, revision, version ?? '', 'no root license/notice'].join('\t'));
    for (const name of names) {
      const text = gh(`repos/${repo}/contents/${encodeURIComponent(name)}?ref=${revision}`, ...raw);
      console.log([group, repo, revision, version ?? '', kind(text), name, text.trim().split('\n')[0]].join('\t'));
    }
  }
}
