interface Trial {
  variant: string;
  lines: number;
  base: number;
  one: number;
  three: number | null;
  nine: number | null;
  ten: number | null;
  released: number;
  cold: number | null;
  warm: number[];
}

const log = process.argv[2];
if (!log) throw Error('Pass the raw benchmark log path');
const rows: Trial[] = (await Bun.file(log).text()).split('\n')
  .filter(line => line.startsWith('{')).map(line => JSON.parse(line));
if (!rows.length) throw Error('No successful trials');

function stats(values: number[], unit: number) {
  const ordered = values.toSorted((a, b) => a - b);
  const median = (ordered[Math.floor((ordered.length - 1) / 2)] + ordered[Math.floor(ordered.length / 2)]) / 2;
  const format = (value: number) => (value / unit).toFixed(2);
  return `${format(median)} [${format(ordered[0])}, ${format(ordered.at(-1) ?? NaN)}]`;
}

for (const name of new Set(rows.map(row => row.variant))) {
  for (const lines of [200, 2_000, 20_000]) {
    const slice = rows.filter(row => row.variant === name && row.lines === lines);
    if (!slice.length) continue;
    const mib = (field: (row: Trial) => number) => stats(slice.map(field), 2 ** 20);
    console.log(`${name} ${lines} n=${slice.length} baseline=${mib(r => r.base)} one=${mib(r => r.one - r.base)} after=${mib(r => r.released - r.base)} returned=${mib(r => (r.ten ?? r.one) - r.released)}`);
    if (lines !== 2_000) continue;
    const stack = slice.filter(row => row.three !== null && row.nine !== null && row.ten !== null);
    if (stack.length !== slice.length || slice.some(row => row.cold === null || row.warm.length !== 30)) {
      throw Error(`Incomplete key or stack data for ${name}`);
    }
    console.log(`  three=${mib(r => (r.three ?? NaN) - r.base)} ten=${mib(r => (r.ten ?? NaN) - r.base)} tenth=${mib(r => (r.ten ?? NaN) - (r.nine ?? NaN))}`);
    const keys = slice.flatMap(row => row.warm).toSorted((a, b) => a - b);
    const slow = keys.filter(ms => ms > 16_000_000).length;
    console.log(`  cold=${stats(slice.map(r => r.cold ?? NaN), 1e6)} warm=${stats(keys, 1e6)} p95=${(keys[Math.ceil(keys.length * 0.95) - 1] / 1e6).toFixed(2)} keysOver16ms=${slow}/${keys.length}`);
  }
}
