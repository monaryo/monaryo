// dist/cjs altındaki .js dosyalarının CommonJS olarak yüklenmesi için iç package.json yazar.
import { writeFileSync } from 'node:fs';

writeFileSync(
  new URL('../dist/cjs/package.json', import.meta.url),
  JSON.stringify({ type: 'commonjs' }, null, 2) + '\n',
);
