// Testler için sahte fetch ve örnek veri yardımcıları.
import { readFileSync } from 'node:fs';

export function fixture(name: string): any {
  return JSON.parse(readFileSync(new URL(`./fixtures/${name}`, import.meta.url), 'utf8'));
}

export function fixtureText(name: string): string {
  return readFileSync(new URL(`./fixtures/${name}`, import.meta.url), 'utf8');
}

export interface RecordedCall {
  url: string;
  method: string;
  headers: Record<string, string>;
  body: unknown;
}

export type Responder = (call: RecordedCall) => Response | Promise<Response>;

export function json(status: number, body: unknown, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', ...headers } });
}

/** Her çağrıyı kaydeden, yanıtları sırayla (ya da tek bir fonksiyondan) üreten sahte fetch. */
export function mockFetch(...responders: Array<Responder | Response>) {
  const calls: RecordedCall[] = [];
  const fetch = async (input: string, init: RequestInit): Promise<Response> => {
    const headers: Record<string, string> = {};
    new Headers(init.headers).forEach((value, key) => {
      headers[key] = value;
    });
    const call: RecordedCall = {
      url: input,
      method: init.method ?? 'GET',
      headers,
      body: typeof init.body === 'string' ? JSON.parse(init.body) : undefined,
    };
    calls.push(call);
    const responder = responders.length > 1 ? responders.shift()! : responders[0];
    if (!responder) throw new Error('beklenmeyen istek: ' + input);
    return typeof responder === 'function' ? responder(call) : responder.clone();
  };
  return { fetch, calls };
}

/** Ağ hatasını taklit eder (fetch'in TypeError fırlatması). */
export const offline: Responder = () => {
  throw new TypeError('fetch failed');
};

/** İstenen kimlikle örnek abone yanıtı üretir. */
export function subscriberFor(appUserId: string, overrides: Record<string, unknown> = {}): unknown {
  const body = fixture('subscriber.json');
  body.subscriber.appUserId = appUserId;
  Object.assign(body.subscriber, overrides);
  return body;
}

export function decodedPathId(url: string): string {
  const match = /\/sdk\/v1\/subscribers\/([^/?]+)/.exec(url);
  return match ? decodeURIComponent(match[1]!) : '';
}

/** Sözleşmedeki örnek paywall belgesi (contracts/examples/paywall-v1.example.json); her çağrıda yeni kopya. */
export function paywallExample(): any {
  return JSON.parse(readFileSync(new URL('../../../contracts/examples/paywall-v1.example.json', import.meta.url), 'utf8'));
}

/** Sözleşmedeki örnek karşılama akışı (contracts/examples/flow-v1.example.json); her çağrıda yeni kopya. */
export function flowExample(): any {
  return JSON.parse(readFileSync(new URL('../../../contracts/examples/flow-v1.example.json', import.meta.url), 'utf8'));
}

/** Varsayılan teklife örnek paywall'u ve deney bilgisini ekleyen `/offerings` yanıtı (sözleşme 3.4.1). */
export function offeringsWithPaywall(document: unknown = paywallExample()): any {
  const body = fixture('offerings.json');
  body.offerings[0].paywall = { id: 'default', version: 3, experimentId: 'exp_1', variant: 'b', document };
  body.experiment = { id: 'exp_1', variant: 'b' };
  return body;
}
