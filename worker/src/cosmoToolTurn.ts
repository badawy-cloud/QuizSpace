/**
 * One Cosmo turn with the whole tool set, shared by both chat routes.
 *
 * The two routes used to disagree about what a turn is. `/api/ai/chat/stream` gave the model the tool
 * instruction and let it call tools until it had an answer. `/api/ai/chat` - the route both clients send
 * every file turn to - gave the model no tool prompt at all, and instead picked ONE specialised loop by
 * keyword: convert, edit or PDF. A request that crossed those lines half-completed («استخرج الصفحات ٢-٥
 * وبعدين لخّصهم PDF» extracted and never summarised), and a tool outside the chosen subset was refused as
 * "غير متاحة هنا" - `create_file` inside the PDF loop, for instance.
 *
 * The guards the specialised loops existed for are not in the loops: they are inside runCosmoTool
 * (read-before-edit through `state`, placeholder refusal, size and page review before storing). So one
 * loop with the full tool set keeps every guard and loses only the keyword gate.
 *
 * What has to travel with it, because the tools refuse without it:
 *   - `requestText`: create_file checks the user's own words before it makes a file.
 *   - `state`: the shared read-before-edit flag, created once per turn and passed to every tool call.
 */
import {
  COSMO_ASK_TOPIC_TEXT,
  COSMO_MAX_TOOL_ROUNDS,
  buildCosmoFileContentInstruction,
  buildCosmoImagePrompt,
  decideCosmoDeterministicRoute,
  detectConvertIntent,
  detectEditIntent,
  detectFileIntent,
  detectImageIntent,
  detectPdfIntent,
  detectQuestionPagesIntent,
  detectQuizIntent,
  detectWebSearchIntent,
  fileFormatFromPrompt,
  fileRequestReferencesAttachment,
  hasPointableSubject,
  parseQuestionsFromText,
  deliverFileViaTool,
  enforceFileTruth,
  fileDeliveryText,
  parseToolCall,
  recoverUnkeptPromise,
  runCosmoTool,
  sanitizeCosmoText,
  webSearchQueryFromPrompt,
} from './cosmoTools';
import type { CosmoAttachment, CosmoToolOutcome } from './cosmoTools';
import type { Env } from './platform';
import { generateWithProviderChain } from './providerChain';
import { tryCosmoGateway } from './cosmoGateway';
import { PERSONAL_FILE_GATEWAY_UNAVAILABLE_AR, personalMuseFileMode } from './personalFileGate';

/**
 * Honest disclosure, in the reply itself and in the clients' UI text:
 * image generation (SenseNova) and web search are external tools Cosmo
 * invokes; Cosmo's own words in personal mode come through the personal
 * Muse gateway, never from a provider model answering as Cosmo.
 */
export const COSMO_IMAGE_TOOL_DISCLOSURE_AR =
  'ملحوظة صريحة: الصورة بتتولد بأداة صور خارجية (SenseNova) بيستدعيها كوزمو عند الحاجة.';
export const COSMO_WEB_TOOL_DISCLOSURE_AR =
  'ملحوظة صريحة: البحث في الويب أداة خارجية بيستدعيها كوزمو عند الحاجة، والإجابة مبنية على المصادر المذكورة.';
export const COSMO_GATEWAY_UNAVAILABLE_AR =
  'كوزمو مش متاح دلوقتي عبر بوابته الشخصية، ومش هنبدّله بنموذج تاني يرد باسمه. حاول تاني بعد شوية، ومفيش حاجة اتخصمت منك.';
import { SEARCH_SYNTHESIS_INSTRUCTION, annotateEmbeddedSourceBlock, guardOfficialClaim, type SearchSource } from './cosmoSearchSources';

export interface CosmoToolTurnEvent {
  cosmo_tool?: { name: string; status: 'running' | 'done' | 'error'; label?: string };
  cosmo_action?: unknown;
}

export interface CosmoToolTurnArgs {
  env: Env;
  request: Request;
  userId: string;
  isGuest: boolean;
  /** The conversation, already carrying the tool instruction in its system message. */
  messages: Array<{ role: string; content: unknown }>;
  /** The user's own words, for the intent safety nets (file and quiz). */
  prompt: string;
  /** The attached file's name, for the quiz label. */
  attachmentName?: string;
  /** The file's own bytes, for the tools that read and edit it. */
  attachment?: CosmoAttachment;
  attachments?: CosmoAttachment[];
  reasoning_effort?: 'low' | 'medium' | 'high';
  /** The client asked the server to own the quiz job (quizJobHandoff), with the ids that key it. */
  quizJobHandoff?: boolean;
  /** Incognito turn: tools must not store bytes or hand jobs to server queues. */
  noStore?: boolean;
  conversationId?: string;
  clientMessageId?: string;
  /** Needed by the handoff's database work, and by the inline start when the queue refuses. */
  authHeader?: string;
  executionCtx?: { waitUntil(promise: Promise<unknown>): void };
  /** Streaming routes pass their send; a plain route passes nothing and gets the events back. */
  onEvent?: (event: CosmoToolTurnEvent) => void;
}

export interface CosmoToolTurnResult {
  text: string;
  provider?: string;
  model?: string;
  used: string[];
  actions: string[];
  startedQuiz: boolean;
  madeFile: boolean;
  toolErrored: boolean;
  events: CosmoToolTurnEvent[];
}

/**
 * Whether this turn should be forced into the quiz pipeline.
 *
 * A request that asks for a file - or names the file it wants - is a file turn, and the quiz net stands
 * down even when the sentence carries the word «الأسئلة». On a study site that word appears in most file
 * requests, and «اعمل من الملف ملف PDF فيه نسخة مختصرة من الأسئلة» was starting a quiz instead of making
 * the PDF. The distinction is what the member asked for, not which noun appears in the sentence.
 */
export function shouldForceQuiz(prompt: string, attachmentName?: string): boolean {
  if (detectFileIntent(prompt, Boolean(attachmentName))) return false;
  return detectQuizIntent(prompt) !== null;
}

export async function runCosmoToolTurn(args: CosmoToolTurnArgs): Promise<CosmoToolTurnResult> {
  const { env, request, userId, isGuest, messages, prompt } = args;
  // Personal mode invariant, enforced here as well as at the routes: this
  // loop's model is an external provider, so a turn still carrying a member
  // file must never enter it. The routes classify file turns first
  // (cosmoPersonalToolRoute.ts) and only hand this loop file-free turns;
  // anything else that reaches here is refused honestly, with no provider
  // call and nothing deducted, instead of leaking the prepared file text.
  if (personalMuseFileMode(env) && (args.attachment || (args.attachments && args.attachments.length))) {
    return {
      text: PERSONAL_FILE_GATEWAY_UNAVAILABLE_AR,
      provider: 'deterministic', model: 'server-decision',
      used: [], actions: [], startedQuiz: false, madeFile: false, toolErrored: true, events: [],
    };
  }
  const events: CosmoToolTurnEvent[] = [];
  const emit = (event: CosmoToolTurnEvent) => {
    events.push(event);
    args.onEvent?.(event);
  };
  const work = [...messages] as any[];
  const requestOptions = { timeoutMs: 60_000, reasoning_effort: args.reasoning_effort, preferInception: true };
  const ctx = {
    env, request, userId, isGuest,
    prompt,
    attachment: args.attachment,
    attachments: args.attachments,
    quizJobHandoff: args.quizJobHandoff,
    noStore: args.noStore,
    conversationId: args.conversationId,
    clientMessageId: args.clientMessageId,
    authHeader: args.authHeader,
    executionCtx: args.executionCtx,
  } as any;
  // One state for the whole turn: read_file sets it and the edit tools read it, whichever round they run in.
  const state = { read: false };
  // Personal-Muse mode (manager decision, 2027-01-01): reasoning and chat
  // go through the personal Muse gateway only. Deterministic tools still
  // run server-side (SenseNova image generation, web search, quiz handoff,
  // office conversion); no provider model decides or answers as Cosmo.
  const personal = personalMuseFileMode(env);
  const historyForGateway = () => work
    .filter((message: any) => (message.role === 'user' || message.role === 'assistant') && typeof message.content === 'string')
    .slice(0, -1)
    .slice(-12)
    .map((message: any) => ({ role: message.role, content: message.content }));
  const requestTextForEarly = () => work.filter((message: any) => message.role === 'user').slice(-6)
    .map((message: any) => (typeof message.content === 'string' ? message.content : ''))
    .join('\n');
  const imagePromptFromContext = () => buildCosmoImagePrompt(prompt, work
    .filter((message: any) => (message.role === 'user' || message.role === 'assistant') && typeof message.content === 'string')
    .map((message: any) => ({ role: message.role, text: message.content })));

  // Deterministic routing BEFORE any model reply: a clear Arabic image or
  // designed-question-pages request invokes its tool directly. The live
  // failure was the model (pool or fallback) refusing a capability the
  // platform has, so the model never gets to decide these turns.
  const deterministicRoute = decideCosmoDeterministicRoute(prompt);
  if (deterministicRoute === 'generate_image') {
    emit({ cosmo_tool: { name: 'generate_image', status: 'running' } });
    const outcome = await runCosmoTool(
      { name: 'generate_image', args: { prompt: imagePromptFromContext(), caption: prompt.slice(0, 80) } },
      { ...ctx, requestText: requestTextForEarly(), state },
    );
    emit({ cosmo_tool: { name: 'generate_image', status: outcome.ok ? 'done' : 'error', label: outcome.label } });
    if (outcome.action) emit({ cosmo_action: outcome.action });
    return {
      text: outcome.action ? `تمام! بدأت توليد الصورة، وهتظهر هنا أول ما تخلص.\n\n${COSMO_IMAGE_TOOL_DISCLOSURE_AR}` : outcome.result,
      provider: 'deterministic', model: 'server-decision',
      used: outcome.ok ? ['generate_image'] : [],
      actions: outcome.action ? [outcome.action.type] : [],
      startedQuiz: false, madeFile: false, toolErrored: !outcome.ok, events,
    };
  }
  if (deterministicRoute === 'design_question_pages') {
    const includeAnswers = /(مع\s*(?:الإجابات|الاجابات|الحلول)|بالإجابات|بالاجابات|with answers)/i.test(prompt);
    const titleMatch = /(?:بعنوان|عنوانها|اسمها)\s*[:«"]?\s*([^\n،.]{2,80})/.exec(prompt);
    const title = (titleMatch?.[1] || args.attachmentName?.replace(/\.[^.]+$/, '') || 'أسئلة مصممة').slice(0, 120);
    // Questions already in the conversation are parsed exactly; only when
    // none are parseable does the model get one forced tool-call round to
    // lift them from the attachment/context verbatim.
    let questions = parseQuestionsFromText(requestTextForEarly());
    if (!questions.length && !personal) {
      const forced = await generateWithProviderChain(env as any, [
        ...work,
        { role: 'user', content: 'المستخدم طلب وضع الأسئلة في صور مصممة وتجميعها PDF، وأنت تقدر تنفذ ده بأداة design_question_pages. ممنوع الرفض وممنوع أي نص عادي. ردك كله نداء أداة واحد فقط: <tool_call>{"name":"design_question_pages","args":{"title":"عنوان قصير","questions":[{"text":"نص السؤال بالحرف من الملف/المحادثة","options":["اختيار"],"answer":"الإجابة إن وُجدت"}],"includeAnswers":' + String(includeAnswers) + '}}</tool_call> الأسئلة من الملف المرفق أو المحادثة كما هي بدون اختراع أو تغيير.' },
      ], requestOptions);
      const call = parseToolCall(forced.text);
      if (call?.name === 'design_question_pages' && Array.isArray(call.args.questions)) {
        questions = (call.args.questions as any[]).filter(q => q && typeof q.text === 'string');
      }
    }
    emit({ cosmo_tool: { name: 'design_question_pages', status: 'running' } });
    const outcome = await runCosmoTool(
      { name: 'design_question_pages', args: { title, questions, includeAnswers } },
      { ...ctx, requestText: requestTextForEarly(), state },
    );
    emit({ cosmo_tool: { name: 'design_question_pages', status: outcome.ok ? 'done' : 'error', label: outcome.label } });
    if (outcome.action) emit({ cosmo_action: outcome.action });
    return {
      text: outcome.action
        ? `تمام! صممت ${questions.length} سؤال في صور صفحات وملف PDF واحد${includeAnswers ? ' والإجابات في صفحة منفصلة أخيرة' : ' (أسئلة بس، من غير إجابات)'}، وهيظهروا هنا.`
        : 'أقدر أصمم الأسئلة في صور وأجمعها PDF، بس الأسئلة نفسها مش موجودة في المحادثة ولا في ملف مرفق دلوقتي. ابعت الأسئلة أو ارفع الملف اللي فيه الأسئلة وأنا أصممها على طول.',
      provider: 'deterministic', model: 'server-decision',
      used: outcome.ok ? ['design_question_pages'] : [],
      actions: outcome.action ? [outcome.action.type] : [],
      startedQuiz: false, madeFile: Boolean(outcome.action), toolErrored: !outcome.ok, events,
    };
  }

  // Deterministic file route, before any model reply, for the same reason as the image route:
  // a request that names its topic («اعمل PDF صفحة واحدة فيه ملخص التهاب الضرع في 5 نقط») must
  // end with a file card, not with a clarifying question or choices about a stale attachment an
  // earlier turn left in the chat. Edit/convert/PDF-page work on the attachment itself stays
  // with the tool loop below, and a file request with no topic and no attachment reference is
  // left to ask its one question.
  const intentAttachment = args.attachment ?? args.attachments?.[0] ?? null;
  const fileRoute = detectFileIntent(prompt, Boolean(args.attachmentName || intentAttachment))
    && !detectQuestionPagesIntent(prompt)
    && !detectConvertIntent(prompt, intentAttachment)
    && !detectEditIntent(prompt, intentAttachment)
    && !detectPdfIntent(prompt, intentAttachment)
    // Editing the file he already has is tool-loop work, not a fresh file about a topic.
    && !(intentAttachment && /(عدّل|عدل|غيّر|غير|بدّل|بدل|أضف|اضف|ضيف|احذف|امسح|املأ|حدّث|صحّح|edit|change|update|replace)/i.test(prompt))
    && (hasPointableSubject(prompt) || fileRequestReferencesAttachment(prompt));
  if (fileRoute) {
    emit({ cosmo_tool: { name: 'create_file', status: 'running' } });
    if (personal) {
      // The file's content is reasoning: the personal Muse writes it through
      // the gateway and the server wraps it into the same validated
      // create_file action. No provider model writes as Cosmo.
      const gateway = await tryCosmoGateway(env, {
        prompt: `${buildCosmoFileContentInstruction(prompt)}\n\nطلب المستخدم وسياق المحادثة:\n${requestTextForEarly().slice(-6_000)}`,
        history: historyForGateway(),
        conversationId: args.conversationId,
        userId,
        explain: true,
      });
      let outcome: CosmoToolOutcome | null = null;
      const content = sanitizeCosmoText(String(gateway?.text || ''))
        .replace(/^```(?:markdown|md|text)?\s*\n?/i, '')
        .replace(/\n?```\s*$/, '')
        .trim()
        .slice(0, 40_000);
      if (content.length >= 80 && !parseToolCall(content)) {
        const heading = /^#\s+(.+)$/m.exec(content)?.[1]?.replace(/[*_`]/g, '').trim();
        outcome = await runCosmoTool(
          { name: 'create_file', args: { format: fileFormatFromPrompt(prompt), title: (heading || prompt).slice(0, 120), content } },
          { ...ctx, requestText: requestTextForEarly(), state },
        );
      }
      emit({ cosmo_tool: { name: 'create_file', status: outcome?.action ? 'done' : 'error', label: outcome?.label } });
      if (outcome?.action) emit({ cosmo_action: outcome.action });
      return {
        text: outcome?.action
          ? fileDeliveryText(outcome.action)
          : enforceFileTruth('', false, true, true, args.attachmentName || intentAttachment?.name || null, prompt),
        provider: 'cosmo-gateway', model: 'personal-muse',
        used: outcome?.ok ? ['create_file'] : [],
        actions: outcome?.action ? [outcome.action.type] : [],
        startedQuiz: false, madeFile: Boolean(outcome?.action), toolErrored: !outcome?.action, events,
      };
    }
    const delivered = await deliverFileViaTool(env as any, work, '', { ...ctx, requestText: requestTextForEarly(), state }, requestOptions);
    const outcome = delivered?.outcome;
    emit({ cosmo_tool: { name: 'create_file', status: outcome?.action ? 'done' : 'error', label: outcome?.label } });
    if (outcome?.action) emit({ cosmo_action: outcome.action });
    return {
      text: outcome?.action
        ? fileDeliveryText(outcome.action)
        : enforceFileTruth(
          outcome?.askTopic ? COSMO_ASK_TOPIC_TEXT : '',
          false,
          true,
          Boolean(outcome && !outcome.ok && !outcome.askTopic),
          args.attachmentName || intentAttachment?.name || null,
          prompt,
        ),
      provider: 'deterministic', model: 'server-decision',
      used: outcome?.ok ? ['create_file'] : [],
      actions: outcome?.action ? [outcome.action.type] : [],
      startedQuiz: false, madeFile: Boolean(outcome?.action), toolErrored: !outcome?.action, events,
    };
  }

  // Deterministic web-search route. An explicit «ابحث في الويب» turn never enters the gateway
  // pool (no tools there), so it is answered here: from the results the web client already
  // fetched and embedded in the prompt when they are present, otherwise by running the real
  // web_search tool. A search failure returns its named cause; it never becomes the generic
  // gateway-unavailable line.
  if (detectWebSearchIntent(prompt)) {
    const embedded = prompt.includes('نتائج البحث') && /URL:\s*https?:\/\//.test(prompt);
    let sourceBlock = '';
    if (embedded) {
      sourceBlock = prompt.slice(prompt.indexOf('نتائج البحث'));
    } else {
      emit({ cosmo_tool: { name: 'web_search', status: 'running' } });
      const outcome = await runCosmoTool(
        { name: 'web_search', args: { query: webSearchQueryFromPrompt(prompt) } },
        { ...ctx, requestText: requestTextForEarly(), state },
      );
      emit({ cosmo_tool: { name: 'web_search', status: outcome.ok ? 'done' : 'error', label: outcome.label } });
      if (!outcome.ok) {
        return {
          text: outcome.result,
          provider: 'deterministic', model: 'server-decision',
          used: [], actions: [], startedQuiz: false, madeFile: false, toolErrored: true, events,
        };
      }
      if (outcome.result.trim() === 'لا نتائج.') {
        return {
          text: 'بحثت في الويب وملقيتش نتائج أقدر أبني عليها إجابة بمصدر. جرّب تصيغ البحث بكلمات تانية.',
          provider: 'deterministic', model: 'server-decision',
          used: ['web_search'], actions: [], startedQuiz: false, madeFile: false, toolErrored: false, events,
        };
      }
      sourceBlock = outcome.result;
    }
    // Rank and label by source quality on both paths (the tool block is
    // already labelled; re-annotating it is idempotent once its citation
    // rules are lifted out, and the client-embedded block arrives raw).
    // Official/reputable first, social media dropped when anything else
    // exists, «مصدر غير رسمي» when it is all there is — a Facebook page
    // must never be cited as official central-bank data (live 2026-12-31).
    let searchSources: SearchSource[] = [];
    const annotated = annotateEmbeddedSourceBlock(sourceBlock.replace(SEARCH_SYNTHESIS_INSTRUCTION, ''));
    if (annotated) {
      sourceBlock = annotated.text;
      searchSources = annotated.sources;
    }
    const sourceLines = [...sourceBlock.matchAll(/\[(\d+)\]\s*([^\n]+)\nURL:\s*(https?:\/\/\S+)/g)]
      .map(match => `- [${match[2].trim()}](${match[3]})`);
    const sourcesText = sourceLines.length ? `\n\nالمصادر:\n${sourceLines.join('\n')}` : '';
    let answer = '';
    try {
      // Web search itself is an external tool Cosmo invokes; synthesising
      // the answer is reasoning, so in personal mode the personal Muse
      // does it through the gateway. If the gateway cannot answer, the
      // sourced results stand on their own below — no provider substitute.
      const synthesisPrompt = `أجب عن طلب المستخدم معتمدًا على نتائج البحث دي فقط، واذكر المصدر برابطه جنب المعلومة اللي جت منه، وميّز بين اللي في المصادر وأي استنتاج. لو النتائج مش كفاية للإجابة قول كده صريح بدل ما تخمّن.\n\nطلب المستخدم: ${prompt.slice(0, 1_000)}\n\n${sourceBlock.slice(0, 8000)}`;
      if (personal) {
        const gateway = await tryCosmoGateway(env, {
          prompt: synthesisPrompt,
          history: historyForGateway(),
          conversationId: args.conversationId,
          userId,
          explain: true,
        });
        answer = sanitizeCosmoText(gateway?.text || '');
      } else {
        const replied = await generateWithProviderChain(env as any, [
          ...work,
          { role: 'user', content: synthesisPrompt },
        ], requestOptions);
        answer = sanitizeCosmoText(replied.text || '');
      }
      if (parseToolCall(answer)) answer = '';
      // Backstop behind the citation rules: no official source, no
      // «بيانات رسمية من البنك المركزي» claim left standing uncorrected.
      if (answer) answer = guardOfficialClaim(answer, searchSources);
    } catch (error) {
      console.warn('cosmo web search answer failed; returning sourced results', error);
    }
    return {
      text: `${answer
        ? (answer.includes('http') ? answer : `${answer}${sourcesText}`)
        : `دي نتائج البحث اللي وصلت، والمصادر تحتها:${sourcesText}`}\n\n${COSMO_WEB_TOOL_DISCLOSURE_AR}`,
      provider: 'deterministic', model: 'server-decision',
      used: ['web_search'], actions: [], startedQuiz: false, madeFile: false, toolErrored: false, events,
    };
  }

  if (personal) {
    // Everything past the deterministic routes is reasoning or chat: the
    // personal Muse gateway only. Two deterministic tools still run
    // server-side first — the quiz handoff and the local office-to-PDF
    // conversion — because no model judgement is involved in either.
    const quizIntent = shouldForceQuiz(prompt, args.attachmentName) ? detectQuizIntent(prompt) : null;
    if (quizIntent) {
      emit({ cosmo_tool: { name: 'generate_quiz', status: 'running' } });
      const outcome = await runCosmoTool(
        { name: 'generate_quiz', args: { ...quizIntent } },
        { ...ctx, requestText: requestTextForEarly(), state },
      );
      emit({ cosmo_tool: { name: 'generate_quiz', status: outcome.ok ? 'done' : 'error', label: outcome.label } });
      if (outcome.action) emit({ cosmo_action: outcome.action });
      return {
        text: outcome.action
          ? `تمام! بدأت توليد الاختبار عن «${quizIntent.topic.slice(0, 80)}»، وهيظهر هنا أول ما يخلص.`
          : outcome.result,
        provider: 'deterministic', model: 'server-decision',
        used: outcome.ok ? ['generate_quiz'] : [],
        actions: outcome.action ? [outcome.action.type] : [],
        startedQuiz: Boolean(outcome.action), madeFile: false, toolErrored: !outcome.ok, events,
      };
    }
    if (intentAttachment && detectConvertIntent(prompt, intentAttachment)) {
      emit({ cosmo_tool: { name: 'office_to_pdf', status: 'running' } });
      const outcome = await runCosmoTool(
        { name: 'office_to_pdf', args: {} },
        { ...ctx, requestText: requestTextForEarly(), state },
      );
      emit({ cosmo_tool: { name: 'office_to_pdf', status: outcome.ok ? 'done' : 'error', label: outcome.label } });
      if (outcome.action) emit({ cosmo_action: outcome.action });
      const receipt = outcome.action && 'receipt' in outcome.action ? outcome.action.receipt : undefined;
      return {
        text: receipt || outcome.result,
        provider: 'deterministic', model: 'server-decision',
        used: outcome.ok ? ['office_to_pdf'] : [],
        actions: outcome.action ? [outcome.action.type] : [],
        startedQuiz: false, madeFile: Boolean(outcome.action), toolErrored: !outcome.ok, events,
      };
    }
    const lastUser = [...work].reverse().find((message: any) => message.role === 'user' && typeof message.content === 'string');
    const gateway = await tryCosmoGateway(env, {
      prompt: `${intentAttachment ? 'طلب على ملف مرفق: لو الطلب تعديل أو تحويل على الملف نفسه ومش قادر تنفذه فعليًا من هنا، قول كده صريح وممنوع تدّعي إن ملفًا جديدًا اتعمل.\n\n' : ''}${String(lastUser?.content || prompt)}`,
      history: historyForGateway(),
      conversationId: args.conversationId,
      userId,
      explain: true,
    });
    if (gateway?.text?.trim()) {
      return {
        text: sanitizeCosmoText(gateway.text),
        provider: 'cosmo-gateway', model: 'personal-muse',
        used: [], actions: [], startedQuiz: false, madeFile: false, toolErrored: false, events,
      };
    }
    return {
      text: COSMO_GATEWAY_UNAVAILABLE_AR,
      provider: 'cosmo-gateway', model: 'personal-muse',
      used: [], actions: [], startedQuiz: false, madeFile: false, toolErrored: true, events,
    };
  }

  let result = await generateWithProviderChain(env as any, work, requestOptions);
  let rounds = 0;
  let startedQuiz = false;
  let madeFile = false;
  let toolErrored = false;
  const used: string[] = [];
  const actionsRun: string[] = [];
  const requestTextFor = () => work.filter((message: any) => message.role === 'user').slice(-4)
    .map((message: any) => (typeof message.content === 'string' ? message.content : ''))
    .join('\n');

  for (;;) {
    const call = parseToolCall(result.text);
    if (!call) break;
    if (rounds >= COSMO_MAX_TOOL_ROUNDS) {
      work.push({ role: 'assistant', content: result.text }, { role: 'user', content: 'وصلت للحد الأقصى من الأدوات. أجب الآن مباشرة بما لديك بدون نداء أدوات.' });
      result = await generateWithProviderChain(env as any, work, requestOptions);
      if (parseToolCall(result.text)) result = { ...result, text: 'تعذر إكمال الطلب بالأدوات المتاحة. حاول صياغته بشكل آخر.' };
      break;
    }
    rounds += 1;
    emit({ cosmo_tool: { name: call.name, status: 'running' } });
    const outcome = await runCosmoTool(call, { ...ctx, requestText: requestTextFor(), state });
    if (outcome.ok) used.push(call.name);
    emit({ cosmo_tool: { name: call.name, status: outcome.ok ? 'done' : 'error', label: outcome.label } });
    if (outcome.ok === false && !outcome.askTopic) toolErrored = true;
    if (outcome.action) {
      if (outcome.action.type === 'generate_quiz') startedQuiz = true;
      if (outcome.action.type === 'file') madeFile = true;
      actionsRun.push(outcome.action.type);
      emit({ cosmo_action: outcome.action });
    }
    work.push(
      { role: 'assistant', content: result.text },
      { role: 'user', content: `<tool_result name="${call.name}" ok="${outcome.ok}">\n${outcome.result}\n</tool_result>\nأجب المستخدم الآن بلغته معتمدًا على النتيجة، أو نادِ أداة أخرى إن لزم.` },
    );
    result = await generateWithProviderChain(env as any, work, requestOptions);
  }

  // Safety net: "summarise X as a PDF" must end with a real file, and a reply may only say a file was made
  // when the server really produced one. Same tool, same checks as the attachment route.
  const askedFile = !startedQuiz && detectFileIntent(prompt, Boolean(args.attachmentName));
  if (askedFile && !madeFile) {
    const delivered = await deliverFileViaTool(env as any, work, result.text, { ...ctx, requestText: requestTextFor(), state }, requestOptions);
    const retryOutcome: any = delivered?.outcome;
    if (retryOutcome && retryOutcome.ok === false && !retryOutcome.askTopic) toolErrored = true;
    if (delivered?.outcome.action) {
      emit({ cosmo_tool: { name: 'create_file', status: 'done', label: delivered.outcome.label } });
      emit({ cosmo_action: delivered.outcome.action });
      actionsRun.push(delivered.outcome.action.type);
      madeFile = true;
      result = { ...result, text: fileDeliveryText(delivered.outcome.action) };
    }
  }
  // A refusal that says the request itself is missing what the file needs ends the turn as a question, not as
  // a failure notice: the person answers it in one line and the next message makes the file.
  result = { ...result, text: enforceFileTruth(result.text, madeFile, askedFile, toolErrored, args.attachmentName || args.attachment?.name || (args.attachments?.length ? args.attachments[0]?.name || '' : null), prompt) };

  // Safety net: a clear "make me a quiz" request must always start the real generation pipeline, even when
  // the model answers with narration instead of the tool block. Same tool, same arguments, same client path.
  const forcedQuiz = startedQuiz || !shouldForceQuiz(prompt, args.attachmentName) ? null : detectQuizIntent(prompt);
  if (forcedQuiz) {
    emit({ cosmo_tool: { name: 'generate_quiz', status: 'running' } });
    const outcome = await runCosmoTool(
      { name: 'generate_quiz', args: { ...forcedQuiz } },
      { env, request, userId, isGuest, requestText: requestTextFor(), state } as any,
    );
    emit({ cosmo_tool: { name: 'generate_quiz', status: outcome.ok ? 'done' : 'error', label: outcome.label } });
    if (outcome.action) {
      emit({ cosmo_action: outcome.action });
      actionsRun.push(outcome.action.type);
      startedQuiz = true;
      const fileName = (args.attachmentName || '').trim().slice(0, 60);
      const label = fileName ? `من ملف «${fileName}»` : `عن «${forcedQuiz.topic.slice(0, 80)}»`;
      result = { ...result, text: `تمام! بدأت توليد الاختبار ${label}، وهيظهر هنا أول ما يخلص.` };
    }
  }

  // Safety net: a clear "make me an image" request must start real image generation even if the
  // model only narrated. Same tool, same quota/safety checks.
  if (!actionsRun.includes('image') && detectImageIntent(prompt)) {
    emit({ cosmo_tool: { name: 'generate_image', status: 'running' } });
    const outcome = await runCosmoTool(
      { name: 'generate_image', args: { prompt: imagePromptFromContext(), caption: prompt.slice(0, 80) } },
      { ...ctx, requestText: requestTextFor(), state },
    );
    emit({ cosmo_tool: { name: 'generate_image', status: outcome.ok ? 'done' : 'error', label: outcome.label } });
    if (outcome.action) {
      emit({ cosmo_action: outcome.action });
      actionsRun.push(outcome.action.type);
      result = { ...result, text: `تمام! بدأت توليد الصورة، وهتظهر هنا أول ما تخلص.\n\n${COSMO_IMAGE_TOOL_DISCLOSURE_AR}` };
    } else if (!outcome.ok) {
      result = { ...result, text: outcome.result };
    }
  }

  // A promise the turn did not keep is the fault he hit: «حاضر، هدوّر على الاختبار ده في المنصة. لحظة واحدة.»
  // and then nothing, with no search ever run. One forced round makes the model do what it announced; if it
  // still only promises, the turn ends with the honest line instead of a promise nobody will keep.
  if (!madeFile && !startedQuiz) {
    const recovered = await recoverUnkeptPromise(
      env as any,
      work,
      result.text,
      { ...ctx, requestText: requestTextFor(), state },
      requestOptions,
      { tools: used, actions: actionsRun },
    );
    if (recovered) {
      if (recovered.tool) emit({ cosmo_tool: { name: recovered.tool, status: 'done', label: recovered.label || recovered.tool } });
      if (recovered.action) emit({ cosmo_action: recovered.action });
      result = { ...result, text: recovered.text };
    }
  }

  return {
    text: result.text,
    provider: result.provider,
    model: result.model,
    used,
    actions: actionsRun,
    startedQuiz,
    madeFile,
    toolErrored,
    events,
  };
}

export type { CosmoToolOutcome };
