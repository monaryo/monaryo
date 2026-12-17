// Customer Center'ın iptal ve iade akışı (sözleşme 3.14): ayarın çözümü ve arayüzden bağımsız adımlar. Hazır çizici
// (customer-center-render.ts) bu sınıfı kullanır; özel arayüzler doğrudan kullanabilir.
import { ParseError, isObject } from './parse.js';
import type {
  CustomerCenterConfig,
  CustomerCenterEventInput,
  CustomerCenterFlow,
  CustomerCenterFlowKind,
  CustomerCenterOffer,
  CustomerCenterReason,
  CustomerCenterTarget,
} from './types.js';

/** Anketteki açıklamanın en çok uzunluğu (Unicode kod noktası). */
export const MAX_CUSTOMER_CENTER_COMMENT = 500;

/**
 * Tarayıcıda uygulanabilen teklif türleri. Mağaza satın alması isteyen teklifler (`promotional`, `win_back`, `google_offer`,
 * `switch_plan`) web'de yapılamadığından gösterilmeden atlanır.
 */
export const WEB_CUSTOMER_CENTER_OFFER_TYPES: readonly string[] = ['pause', 'support', 'message', 'promotional_access'];

const text = (value: unknown): string | null => (typeof value === 'string' && value !== '' ? value : null);
const items = (value: unknown): Record<string, unknown>[] => (Array.isArray(value) ? value.filter(isObject) : []);

function parseFlow(value: unknown): CustomerCenterFlow | null {
  if (!isObject(value)) return null;
  const reasons: CustomerCenterReason[] = [];
  for (const reason of items(value['reasons'])) {
    const id = text(reason['id']);
    if (id !== null) reasons.push({ id, title: text(reason['title']), freeText: reason['freeText'] === true, offerId: text(reason['offerId']) });
  }
  return { survey: value['survey'] === true, title: text(value['title']), reasons, defaultOfferId: text(value['defaultOfferId']) };
}

/** `GET /sdk/v1/customer-center` yanıtı. Tanınmayan alanlar yok sayılır, kimliği olmayan kayıt atlanır. */
export function parseCustomerCenterConfig(body: unknown): CustomerCenterConfig {
  if (!isObject(body)) throw new ParseError('customer-center yanıtı bir nesne olmalı');
  const offers: CustomerCenterOffer[] = [];
  for (const offer of items(body['offers'])) {
    const id = text(offer['id']);
    const type = text(offer['type']);
    if (id === null || type === null) continue;
    offers.push({
      id,
      type,
      title: text(offer['title']),
      message: text(offer['message']),
      buttonTitle: text(offer['buttonTitle']),
      productId: text(offer['productId']),
      offerIdentifier: text(offer['offerIdentifier']),
      entitlementId: text(offer['entitlementId']),
      duration: text(offer['duration']),
      url: text(offer['url']),
    });
  }
  const support = isObject(body['support']) ? body['support'] : {};
  return {
    cancel: parseFlow(body['cancel']),
    refund: parseFlow(body['refund']),
    offers,
    support: { email: text(support['email']), url: text(support['url']) },
  };
}

/** Uygulamak için gereken alanı eksik teklif gösterilmez. */
function isUsable(offer: CustomerCenterOffer): boolean {
  switch (offer.type) {
    case 'pause':
      return offer.url?.startsWith('https://') === true;
    case 'message':
      return offer.message !== null;
    case 'switch_plan':
      return offer.productId !== null;
    case 'promotional':
    case 'win_back':
    case 'google_offer':
      return offer.productId !== null && offer.offerIdentifier !== null;
    default:
      return true;
  }
}

export interface CustomerCenterFlowSessionOptions {
  kind: CustomerCenterFlowKind;
  target: CustomerCenterTarget;
  /** Ayarın okunduğu oturum (UUID v4). */
  sessionId: string;
  config: CustomerCenterConfig;
  /** Uygulanabilen teklif türleri; ötekiler gösterilmeden atlanır. Varsayılan {@link WEB_CUSTOMER_CENTER_OFFER_TYPES}. */
  offerTypes?: readonly string[];
  locale?: string | undefined;
  /** Her olayda sırayla çağrılır (ör. `monaryo.trackCustomerCenterEvent`). */
  onEvent: (event: CustomerCenterEventInput) => void;
}

export type CustomerCenterFlowStep = { type: 'survey' } | { type: 'offer'; offer: CustomerCenterOffer } | { type: 'store' };

/**
 * İptal ve iade akışının durumu. Her adımda `skip()` ile doğrudan mağazaya geçilebilir; engelleyen bir adım yoktur. `step`
 * `store` olduğunda mağazanın ekranı açılmalıdır.
 */
export class CustomerCenterFlowSession {
  readonly kind: CustomerCenterFlowKind;
  readonly target: CustomerCenterTarget;
  readonly sessionId: string;
  readonly flow: CustomerCenterFlow;
  private currentStep: CustomerCenterFlowStep = { type: 'store' };
  private reasonId: string | undefined;
  private accepted = false;
  private readonly offers: readonly CustomerCenterOffer[];

  private constructor(
    private readonly options: CustomerCenterFlowSessionOptions,
    flow: CustomerCenterFlow,
  ) {
    const types = options.offerTypes ?? WEB_CUSTOMER_CENTER_OFFER_TYPES;
    this.kind = options.kind;
    this.target = options.target;
    this.sessionId = options.sessionId;
    this.flow = flow;
    this.offers = options.config.offers.filter((offer) => types.includes(offer.type) && isUsable(offer));
    this.emit('flow_started');
    if (flow.survey && flow.reasons.length > 0) this.currentStep = { type: 'survey' };
    else this.showOffer(flow.defaultOfferId);
  }

  /** Akışı başlatır; konsolda kapalıysa `null`. */
  static start(options: CustomerCenterFlowSessionOptions): CustomerCenterFlowSession | null {
    const flow = options.config[options.kind];
    return flow === null ? null : new CustomerCenterFlowSession(options, flow);
  }

  get step(): CustomerCenterFlowStep {
    return this.currentStep;
  }

  /** Nedeni (ve isteğe bağlı açıklamayı) bildirir; nedene bağlı teklif varsa gösterir, yoksa mağazaya geçer. */
  answer(reasonId: string, comment?: string): void {
    const reason = this.flow.reasons.find((item) => item.id === reasonId);
    if (this.currentStep.type !== 'survey' || !reason) return;
    this.reasonId = reasonId;
    const limited = reason.freeText ? [...(comment ?? '').trim()].slice(0, MAX_CUSTOMER_CENTER_COMMENT).join('') : '';
    this.emit('survey_answered', limited === '' ? {} : { comment: limited });
    this.showOffer(reason.offerId);
  }

  /** Anketi ya da teklifi geçip mağazaya gider. */
  skip(): void {
    if (this.currentStep.type === 'store') return;
    // Kabul edip sonra vazgeçen kullanıcı için ikinci bir yanıt yazılmaz.
    if (this.currentStep.type === 'offer' && !this.accepted) this.emit('offer_declined', { offerId: this.currentStep.offer.id });
    this.goToStore();
  }

  /** Kullanıcı gösterilen teklifi kullanmak istedi; bir kez bildirilir. Sonucu sunucu doğrular. */
  accept(): void {
    if (this.currentStep.type !== 'offer' || this.accepted) return;
    this.accepted = true;
    this.emit('offer_accepted', { offerId: this.currentStep.offer.id });
  }

  private showOffer(id: string | null): void {
    const offer = this.offers.find((item) => item.id === id);
    if (!offer) return this.goToStore();
    this.currentStep = { type: 'offer', offer };
    this.emit('offer_shown', { offerId: offer.id });
  }

  private goToStore(): void {
    this.currentStep = { type: 'store' };
    this.emit('flow_continued');
  }

  private emit(
    name: 'flow_started' | 'survey_answered' | 'offer_shown' | 'offer_accepted' | 'offer_declined' | 'flow_continued',
    extra: Pick<CustomerCenterEventInput, 'comment' | 'offerId'> = {},
  ): void {
    const event: CustomerCenterEventInput = {
      type: `${this.kind}_${name}`,
      sessionId: this.sessionId,
      store: this.target.store,
      productId: this.target.productId,
      ...extra,
    };
    if (this.reasonId !== undefined) event.reasonId = this.reasonId;
    if (this.options.locale !== undefined) event.locale = this.options.locale;
    this.options.onEvent(event);
  }
}
