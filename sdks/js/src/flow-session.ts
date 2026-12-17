// Karşılama akışının DOM'dan bağımsız durum makinesi: geçmiş, seçimler, zorunlu sorular, eylemler ve olaylar.
// Çizici (flow-render.ts) bu oturumu kullanır; kendi çizicinizde de kullanabilirsiniz.
import { uuidV4 } from './identity.js';
import type {
  FlowAction,
  FlowChoiceComponent,
  FlowEventInput,
  FlowEventType,
  FlowResult,
  FlowScreen,
  FlowThen,
  MonaryoFlow,
} from './types.js';

export interface FlowSessionOptions {
  /** Olaylara yazılacak yerel ayar. */
  locale?: string;
  /** Her olayda sırayla çağrılır (ör. `monaryo.trackFlowEvent`). */
  onEvent?: (event: FlowEventInput) => void;
}

/**
 * Çizicinin yapması gereken iş. `showPaywall` ve `requestNotifications` bitince (sonuç ne olursa olsun) `resume()`
 * çağrılmalıdır; o ana kadar diğer eylemler yok sayılır.
 */
export type FlowEffect =
  | { type: 'showPaywall'; placement: string }
  | { type: 'requestNotifications' }
  | { type: 'openUrl'; url: string };

function isChoice(component: { type: string }): component is FlowChoiceComponent {
  return component.type === 'singleChoice' || component.type === 'multiChoice';
}

export class FlowSession {
  /** Gösterim kimliği (UUID v4). */
  readonly sessionId = uuidV4();
  private index = 0;
  private sequence = 0;
  private started = false;
  private readonly history: number[] = [];
  private readonly selections = new Map<string, string[]>();
  /** Sunucuya bildirilen son yanıtlar. */
  private readonly reported = new Map<string, string[]>();
  private pendingThen: FlowThen | null = null;
  private finished: FlowResult | null = null;

  constructor(
    private readonly flow: MonaryoFlow,
    private readonly options: FlowSessionOptions = {},
  ) {}

  get screen(): FlowScreen {
    return this.flow.document.screens[this.index]!;
  }

  get screenIndex(): number {
    return this.index;
  }

  get screenCount(): number {
    return this.flow.document.screens.length;
  }

  /** Geçmişte dönülecek ekran var mı? Geri düğmesinin gösterilmesi ayrıca `document.backButton` değerine bağlıdır. */
  get canGoBack(): boolean {
    return this.history.length > 0;
  }

  /** Paywall ya da izin isteği sürüyor mu? */
  get isBusy(): boolean {
    return this.pendingThen !== null;
  }

  /** Akış bittiyse sonucu; sürüyorsa `null`. */
  get result(): FlowResult | null {
    return this.finished;
  }

  /** Akış ekranda göründüğünde bir kez çağrılır. */
  start(): void {
    if (this.started || this.finished) return;
    this.started = true;
    this.emit('flow_viewed');
    this.emit('flow_screen_viewed', { screenId: this.screen.id });
  }

  isSelected(questionId: string, optionId: string): boolean {
    return this.selections.get(questionId)?.includes(optionId) ?? false;
  }

  /** Düğme etkin mi? İlerleten eylemler zorunlu sorular yanıtlanmadan etkin olmaz. */
  isEnabled(action: FlowAction): boolean {
    if (action.type === 'back' || action.type === 'close' || action.type === 'openUrl') return true;
    return this.questions().every((question) => !question.required || (this.selections.get(question.id)?.length ?? 0) > 0);
  }

  /** Seçeneğe dokunma: tek seçimde seçer, çok seçimde açıp kapatır; seçeneğin eylemi varsa hemen çalıştırır. */
  select(questionId: string, optionId: string): FlowEffect | null {
    if (this.blocked) return null;
    const question = this.questions().find((candidate) => candidate.id === questionId);
    const option = question?.options.find((candidate) => candidate.id === optionId);
    if (!question || !option) return null;
    if (question.type === 'singleChoice') {
      this.selections.set(questionId, [optionId]);
    } else {
      const toggled = new Set(this.selections.get(questionId));
      if (!toggled.delete(optionId)) toggled.add(optionId);
      // Yanıt her zaman belge sırasıyla tutulur.
      this.selections.set(
        questionId,
        question.options.map((candidate) => candidate.id).filter((id) => toggled.has(id)),
      );
    }
    return option.action ? this.perform(option.action) : null;
  }

  /** Düğme eylemini çalıştırır. Zorunlu soru yanıtlanmadıysa ya da süren bir iş varsa etkisizdir. */
  perform(action: FlowAction): FlowEffect | null {
    if (this.blocked || !this.isEnabled(action)) return null;
    switch (action.type) {
      case 'showPaywall':
        this.pendingThen = action.then;
        return { type: 'showPaywall', placement: action.placement };
      case 'requestNotifications':
        this.pendingThen = action.then;
        return { type: 'requestNotifications' };
      case 'openUrl':
        return { type: 'openUrl', url: action.url };
      case 'back':
        this.back();
        return null;
      case 'close':
        this.finish('dismissed');
        return null;
      default:
        this.reportAnswers();
        this.advance(action);
        return null;
    }
  }

  /** Ekranın atlama düğmesi: zorunlu soruyu beklemez ve yanıt göndermez. */
  skip(): void {
    const action = this.screen.skip?.action;
    if (!action || this.blocked) return;
    if (action.type === 'close') this.finish('dismissed');
    else this.advance(action);
  }

  /** Geçmişteki önceki ekrana döner; ilk ekranda `false`. */
  back(): boolean {
    if (this.blocked || this.history.length === 0) return false;
    this.show(this.history.pop()!);
    return true;
  }

  /** Kullanıcının kapatma düğmesi; süren bir iş varken etkisizdir. */
  close(): void {
    if (!this.blocked) this.finish('dismissed');
  }

  /** Paywall ya da izin isteği bitti: eylemin `then` değerini uygular. */
  resume(): void {
    const then = this.pendingThen;
    this.pendingThen = null;
    if (then === null || this.finished || then === 'stay') return;
    this.reportAnswers();
    this.advance({ type: then });
  }

  /** Akışı uygulama kapatır; süren iş olsa da geçerlidir. */
  dismiss(): void {
    this.finish('dismissed');
  }

  private get blocked(): boolean {
    return this.finished !== null || this.pendingThen !== null;
  }

  private questions(): FlowChoiceComponent[] {
    return this.screen.components.filter(isChoice);
  }

  private advance(action: FlowAction): void {
    let target = -1;
    if (action.type === 'next') target = this.index + 1;
    else if (action.type === 'goTo') target = this.flow.document.screens.findIndex((screen) => screen.id === action.screenId);
    if (target < 0 || target >= this.screenCount) {
      this.finish('completed');
      return;
    }
    this.history.push(this.index);
    this.show(target);
  }

  private show(index: number): void {
    this.index = index;
    this.emit('flow_screen_viewed', { screenId: this.screen.id });
  }

  /** Ekrandaki yanıtları, yalnız ilk kez ya da değiştiyse bildirir. */
  private reportAnswers(): void {
    for (const { id } of this.questions()) {
      const current = this.selections.get(id) ?? [];
      const previous = this.reported.get(id) ?? [];
      if (current.join() === previous.join()) continue;
      this.reported.set(id, current);
      this.emit('flow_answer', { screenId: this.screen.id, questionId: id, optionIds: [...current] });
    }
  }

  private finish(status: FlowResult['status']): void {
    if (this.finished) return;
    this.pendingThen = null;
    const answers = Object.fromEntries([...this.reported].filter(([, ids]) => ids.length > 0).map(([id, ids]) => [id, [...ids]]));
    this.finished = { status, answers, lastScreenId: this.screen.id };
    this.emit(status === 'completed' ? 'flow_completed' : 'flow_dismissed', { screenId: this.screen.id });
  }

  private emit(type: FlowEventType, fields: Pick<FlowEventInput, 'screenId' | 'questionId' | 'optionIds'> = {}): void {
    const event: FlowEventInput = {
      type,
      flowId: this.flow.id,
      flowVersion: this.flow.version,
      sessionId: this.sessionId,
      sequence: this.sequence++,
      ...fields,
      occurredAt: new Date(),
    };
    if (this.options.locale !== undefined) event.locale = this.options.locale;
    this.options.onEvent?.(event);
  }
}
