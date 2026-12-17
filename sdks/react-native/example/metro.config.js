// Örnek uygulama, paketi bir üst klasörden (file:..) kullanır. Metro'nun paket kaynağını izlemesi ve
// react / react-native'in yalnız bu uygulamadaki kopyalarını kullanması sağlanır.
const path = require('path');
const { getDefaultConfig } = require('expo/metro-config');

const projectRoot = __dirname;
const packageRoot = path.resolve(projectRoot, '..');

const config = getDefaultConfig(projectRoot);

config.watchFolders = [packageRoot];
config.resolver.nodeModulesPaths = [path.resolve(projectRoot, 'node_modules')];
config.resolver.blockList = [
  new RegExp(`${path.resolve(packageRoot, 'node_modules').replace(/[/\\]/g, '[/\\\\]')}[/\\\\](react|react-native)[/\\\\].*`),
];
config.resolver.extraNodeModules = {
  react: path.resolve(projectRoot, 'node_modules/react'),
  'react-native': path.resolve(projectRoot, 'node_modules/react-native'),
};

module.exports = config;
