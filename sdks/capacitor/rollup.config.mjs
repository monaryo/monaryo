// Capacitor eklenti düzeni: ESM çıktısı (tsc) + tarayıcı için IIFE ve CommonJS paketleri.
export default {
  input: 'dist/esm/index.js',
  output: [
    {
      file: 'dist/plugin.js',
      format: 'iife',
      name: 'capacitorMonaryo',
      globals: {
        '@capacitor/core': 'capacitorExports',
        '@monaryo/sdk': 'monaryoSdk',
      },
      exports: 'named',
      sourcemap: true,
      inlineDynamicImports: true,
    },
    {
      file: 'dist/plugin.cjs.js',
      format: 'cjs',
      exports: 'named',
      sourcemap: true,
      inlineDynamicImports: true,
    },
  ],
  external: ['@capacitor/core', '@monaryo/sdk'],
};
