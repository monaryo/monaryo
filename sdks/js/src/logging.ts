// SDK günlüğü: bütün konsol satırları tek bir düzey ayarına bağlıdır.
import { MonaryoError } from './errors.js';

/** Günlük düzeyi. Seçilen düzey ve ondan önemli satırlar konsola yazılır; varsayılan `warn`. */
export type LogLevel = 'none' | 'error' | 'warn' | 'info' | 'debug';

/** Düzeyler, en sessizden en ayrıntılıya. */
export const LOG_LEVELS: readonly LogLevel[] = ['none', 'error', 'warn', 'info', 'debug'];

let current: LogLevel = 'warn';

export function getLogLevel(): LogLevel {
  return current;
}

export function setLogLevel(level: LogLevel): void {
  if (!LOG_LEVELS.includes(level)) {
    throw new MonaryoError({ code: 'configuration_error', status: 0, message: `Monaryo: logLevel şunlardan biri olmalı: ${LOG_LEVELS.join(', ')}` });
  }
  current = level;
}

function write(level: Exclude<LogLevel, 'none'>, message: string, details: unknown[]): void {
  if (LOG_LEVELS.indexOf(level) > LOG_LEVELS.indexOf(current)) return;
  console[level](message, ...details);
}

/** İletiler kimlik, jeton ya da başka kişisel veri taşımamalıdır. */
export const log = {
  error: (message: string, ...details: unknown[]): void => write('error', message, details),
  warn: (message: string, ...details: unknown[]): void => write('warn', message, details),
  info: (message: string, ...details: unknown[]): void => write('info', message, details),
  debug: (message: string, ...details: unknown[]): void => write('debug', message, details),
};
