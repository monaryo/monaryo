/** @type {import('jest').Config} */
module.exports = {
  preset: '@react-native/jest-preset',
  roots: ['<rootDir>/src', '<rootDir>/plugin'],
  testMatch: ['**/__tests__/**/*.test.[jt]s?(x)'],
  modulePathIgnorePatterns: ['<rootDir>/example', '<rootDir>/lib'],
  collectCoverageFrom: ['src/**/*.ts', '!src/**/__tests__/**', '!src/specs/**'],
};
