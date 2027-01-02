import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient, type SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import { decodeProtectedHeader, importX509, jwtVerify, type JWTPayload } from "https://esm.sh/jose@5.10.0";

type FirebaseClaims = JWTPayload & {
  user_id?: string;
  email?: string;
  email_verified?: boolean;
  name?: string;
  picture?: string;
};

type ServiceContext = {
  client: SupabaseClient;
  firebaseProjectId: string;
  supabaseUrl: string;
};

type CertificateCache = {
  expiresAt: number;
  certificates: Record<string, string>;
};

const MAX_EMAIL_LENGTH = 320;
const MAX_UID_LENGTH = 256;
const MAX_QUIZ_ID_LENGTH = 256;

// The web create flow's own limits, kept identical so the app accepts exactly
// what the site accepts: the bucket, the 12 MB cap and the same document types.
const EXTRACTION_UPLOAD_BUCKET = "quiz-extraction-uploads";
const MAX_EXTRACTION_BYTES = 12 * 1024 * 1024;
const EXTRACTION_MIME_TYPES = new Set([
  "application/pdf",
  "image/jpeg",
  "image/png",
  "image/webp",
  "image/gif",
  "image/heic",
  "image/heif",
  "application/msword",
  "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
  "application/vnd.ms-excel",
  "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
  "application/vnd.ms-powerpoint",
  "application/vnd.openxmlformats-officedocument.presentationml.presentation",
  "text/plain",
  "text/markdown",
]);
const MAX_NAME_LENGTH = 160;
const MAX_PHOTO_LENGTH = 2_048;
const MAX_DESCRIPTION_LENGTH = 4_000;
const MAX_CATEGORY_LENGTH = 80;
const MAX_QUESTIONS = 200;
const MAX_QUESTION_LENGTH = 2_000;
const MAX_OPTION_LENGTH = 800;
const MAX_EXPLANATION_LENGTH = 4_000;
const MAX_ANSWERS = 200;
const MAX_FEEDBACK_LENGTH = 2_000;
const MAX_ATTEMPT_KEY_LENGTH = 120;
const MAX_STARS_EXCHANGE = 100_000;
// Profile images live where the web puts them: the public `avatars` bucket,
// avatars under `avatars/<uid>/…`, covers under `covers/<uid>_…`. The app
// prepares the image on the phone (avatar max edge 512, cover max edge
// 1600, the web's own constants) and uploads through a signed URL; these
// caps are the server's backstop, sized for the prepared image, not the
// camera original. The bucket's own limit is 10 MB.
const PROFILE_IMAGE_BUCKET = "avatars";
const PROFILE_IMAGE_MIME_TYPES = new Map([
  ["image/webp", "webp"],
  ["image/jpeg", "jpg"],
  ["image/png", "png"],
]);
const MAX_AVATAR_BYTES = 2 * 1024 * 1024;
const MAX_COVER_BYTES = 6 * 1024 * 1024;
const MAX_FRAME_ID_LENGTH = 100;
// The closed set the database knows (see the level-games migration). The five
// level games play and pay without a daily cap; spin_wheel keeps its one.
const MINI_GAMES = ["secret_word", "cosmic_match", "spin_wheel", "word_hunter", "missing_letters", "sequence_challenge"];
const MAX_GAME_SCORE = 1000000;
const MAX_GAME_LEVEL = 9_999;
const MAX_GAME_STARS = 3;
const certificateUrl = "https://www.googleapis.com/robot/v1/metadata/x509/securetoken@system.gserviceaccount.com";
let certificateCache: CertificateCache | null = null;

function response(body: Record<string, unknown>, status = 200): Response {
  return new Response(status === 204 ? null : JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff",
      "Access-Control-Allow-Origin": "*",
      "Access-Control-Allow-Headers": "authorization, apikey, content-type",
      "Access-Control-Allow-Methods": "POST, OPTIONS",
    },
  });
}

function genericFailure(status = 401): Response {
  return response({ error: "تعذر تأمين جلسة QuizSpace." }, status);
}

function boundedString(value: unknown, maxLength: number): string {
  return typeof value === "string" ? value.trim().slice(0, maxLength) : "";
}

/// Page offset for «عرض المزيد» reads: a non-negative integer, capped so a
/// crafted body cannot ask the database to scan arbitrarily deep.
function boundedOffset(body: Record<string, unknown>): number {
  const requested = Number(body.offset);
  return Number.isInteger(requested) ? Math.min(Math.max(requested, 0), 10000) : 0;
}

function escapeLike(value: string): string {
  return value.replace(/[\\%_]/g, (match) => `\\${match}`);
}

function readBearer(request: Request): string | null {
  const value = request.headers.get("Authorization") ?? "";
  if (!value.startsWith("Bearer ")) return null;
  const token = value.slice("Bearer ".length).trim();
  return token.length >= 100 && token.length <= 16_384 ? token : null;
}

async function getCertificates(): Promise<Record<string, string>> {
  const now = Date.now();
  if (certificateCache && certificateCache.expiresAt > now + 30_000) {
    return certificateCache.certificates;
  }

  const fetched = await fetch(certificateUrl, {
    headers: { Accept: "application/json" },
    signal: AbortSignal.timeout(8_000),
  });
  if (!fetched.ok) throw new Error("firebase_certificates_unavailable");

  const certificates = await fetched.json() as Record<string, string>;
  const maxAge = Number(fetched.headers.get("cache-control")?.match(/max-age=(\d+)/i)?.[1] ?? "300");
  certificateCache = {
    certificates,
    expiresAt: now + Math.max(60, Math.min(maxAge, 3_600)) * 1_000,
  };
  return certificates;
}

async function verifyFirebaseToken(token: string, projectId: string): Promise<FirebaseClaims> {
  const header = decodeProtectedHeader(token);
  if (header.alg !== "RS256" || typeof header.kid !== "string") {
    throw new Error("firebase_token_algorithm_invalid");
  }

  const certificates = await getCertificates();
  const certificate = certificates[header.kid];
  if (!certificate) throw new Error("firebase_certificate_not_found");

  const verified = await jwtVerify(token, await importX509(certificate, "RS256"), {
    algorithms: ["RS256"],
    issuer: `https://securetoken.google.com/${projectId}`,
    audience: projectId,
    clockTolerance: 10,
  });
  const claims = verified.payload as FirebaseClaims;
  const email = boundedString(claims.email, MAX_EMAIL_LENGTH).toLowerCase();
  const uid = boundedString(claims.user_id ?? claims.sub, MAX_UID_LENGTH);
  if (!uid || !email || claims.email_verified !== true) {
    throw new Error("firebase_email_not_verified");
  }
  if (!claims.sub || claims.sub !== uid) throw new Error("firebase_subject_invalid");
  return { ...claims, email, user_id: uid, sub: uid };
}

function createServiceContext(): ServiceContext {
  const url = Deno.env.get("SUPABASE_URL")?.trim();
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")?.trim();
  const firebaseProjectId = (Deno.env.get("FIREBASE_PROJECT_ID")?.trim() || "quiz--space").slice(0, 128);
  if (!url || !serviceRoleKey || !firebaseProjectId) throw new Error("server_configuration_missing");
  return {
    client: createClient(url, serviceRoleKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    }),
    firebaseProjectId,
    supabaseUrl: url.replace(/\/+$/, ""),
  };
}

async function resolveQuizSpaceUid(context: ServiceContext, claims: FirebaseClaims): Promise<{ uid: string; created: boolean }> {
  const firebaseUid = boundedString(claims.user_id ?? claims.sub, MAX_UID_LENGTH);
  const email = boundedString(claims.email, MAX_EMAIL_LENGTH).toLowerCase();
  if (!firebaseUid || !email) throw new Error("identity_missing");

  const rawPhoto = boundedString(claims.picture, MAX_PHOTO_LENGTH);
  let photoUrl = "";
  if (rawPhoto) {
    try {
      const parsed = new URL(rawPhoto);
      if (parsed.protocol === "https:") photoUrl = parsed.toString();
    } catch {
      photoUrl = "";
    }
  }

  const { data, error } = await context.client.rpc("resolve_mobile_firebase_identity", {
    p_firebase_project_id: context.firebaseProjectId,
    p_firebase_uid: firebaseUid,
    p_verified_email: email,
    p_name: boundedString(claims.name, MAX_NAME_LENGTH),
    p_photo_url: photoUrl,
  });
  if (error) {
    const message = error.message || "";
    if (message.includes("ambiguous_legacy_email")) throw new Error("ambiguous_legacy_email");
    if (message.includes("identity_conflict")) throw new Error("identity_conflict");
    if (message.includes("identity_missing")) throw new Error("identity_missing");
    throw new Error("identity_resolution_failed");
  }

  const row = (Array.isArray(data) ? data[0] : data) as Record<string, unknown> | null;
  const uid = boundedString(row?.app_user_uid, MAX_UID_LENGTH);
  if (!uid) throw new Error("identity_resolution_failed");
  return { uid, created: row?.created === true };
}

async function loadProfile(context: ServiceContext, appUid: string): Promise<Record<string, unknown>> {
  const [userResult, quizResult, completionResult] = await Promise.all([
    context.client
      .from("users")
      .select("uid, custom_id, name, bio, location, photo_url, cover_url, active_frame_id, is_premium, is_lifetime, is_founder, renewal_date, plan_id, is_admin, is_suspended, plan_name, xp, gender, birthdate, onboarded, active_verification_badge_id")
      .eq("uid", appUid)
      .limit(1),
    // Every column the home dashboard and the library cards draw. This
    // select used to carry only id/title/description, so the app derived
    // «سؤال محفوظ» / «مرات الحل» / «متوسط التقييم» from fields that were
    // never sent and printed 0 / 0 / — for every account, however much
    // the member had published or been solved. question_count is the
    // stored generated count the web list reads (never the questions
    // array itself). The ceiling matches the web catalog's, so the
    // published count and the sums stop truncating at fifty quizzes.
    context.client
      .from("quizzes")
      .select("id, title, description, category, creator_id, creator_name, question_count, total_plays, avg_rating, ratings_count, time_limit, created_at")
      .eq("creator_id", appUid)
      .order("created_at", { ascending: false })
      .limit(500),
    context.client
      .from("completions")
      .select("score, total_questions, created_at")
      .eq("taker_id", appUid)
      .order("created_at", { ascending: false })
      .limit(100),
  ]);

  if (userResult.error || quizResult.error || completionResult.error) throw new Error("profile_load_failed");
  const user = userResult.data?.[0];
  if (!user) throw new Error("profile_not_found");
  return {
    user,
    quizzes: quizResult.data ?? [],
    completions: completionResult.data ?? [],
  };
}

/// One question as the web stores it (`src/types.ts` Question): id, type
/// (mcq|tf|essay), text, options, correctIndex, correctAnswer. The model
/// answer of an essay rides in correctAnswer exactly like the web, and the
/// capture trigger moves it into private.quiz_answer_keys and strips it from
/// the public row — the private-key handling is the database's, shared with
/// the web, never a second copy here. `question` mirrors `text` because rows
/// the app created before this shape carry that key and old readers use it.
function normalizeQuestions(value: unknown): Record<string, unknown>[] {
  if (!Array.isArray(value) || value.length < 1 || value.length > MAX_QUESTIONS) throw new Error("invalid_questions");
  return value.map((rawQuestion) => {
    if (!rawQuestion || typeof rawQuestion !== "object" || Array.isArray(rawQuestion)) throw new Error("invalid_questions");
    const question = rawQuestion as Record<string, unknown>;
    const text = boundedString(question.text ?? question.question ?? question.questionText, MAX_QUESTION_LENGTH);
    if (!text) throw new Error("invalid_questions");
    const rawType = boundedString(question.type, 16).toLowerCase();
    const type = rawType === "essay" || rawType === "tf" ? rawType : "mcq";
    const id = boundedString(question.id, 200);
    const explanation = boundedString(question.explanation, MAX_EXPLANATION_LENGTH);
    const imageUrl = boundedString(question.imageUrl ?? question.image_url, MAX_PHOTO_LENGTH);
    let cleanImageUrl = "";
    if (imageUrl) {
      let image: URL;
      try {
        image = new URL(imageUrl);
      } catch {
        throw new Error("invalid_questions");
      }
      if (image.protocol !== "https:") throw new Error("invalid_questions");
      cleanImageUrl = image.toString();
    }
    const base: Record<string, unknown> = {
      ...(id ? { id } : {}),
      type,
      text,
      question: text,
      ...(explanation ? { explanation } : {}),
      ...(cleanImageUrl ? { imageUrl: cleanImageUrl } : {}),
    };
    if (type === "essay") {
      // No options, no key index; the model answer is optional on the web
      // (manual grading works without one) and capped like an explanation,
      // not like an option.
      const modelAnswer = boundedString(
        question.correctAnswer ?? question.correct_answer ?? question.modelAnswer,
        MAX_EXPLANATION_LENGTH,
      );
      return { ...base, options: [], correctIndex: 0, correctAnswer: modelAnswer };
    }
    const rawOptions = question.options;
    if (!Array.isArray(rawOptions) || rawOptions.length < 2 || rawOptions.length > 8) throw new Error("invalid_questions");
    const options = rawOptions.map((option) => boundedString(option, MAX_OPTION_LENGTH));
    if (options.some((option) => !option)) throw new Error("invalid_questions");
    if (type === "tf" && options.length !== 2) throw new Error("invalid_questions");
    const rawCorrect = question.correctAnswer ?? question.correct_answer;
    let correctAnswer = boundedString(rawCorrect, MAX_OPTION_LENGTH);
    const numericIndex = typeof rawCorrect === "number" || /^\d+$/.test(correctAnswer) ? Number(rawCorrect) : -1;
    if (numericIndex >= 0 && numericIndex < options.length) correctAnswer = options[numericIndex];
    if (!correctAnswer || !options.includes(correctAnswer)) {
      // The web shape keys by index; accept correctIndex when the answer
      // text is absent (an edit draft round-trips both, a fresh web-shaped
      // payload may carry only the index).
      const rawIndex = Number(question.correctIndex ?? question.correct_index);
      if (Number.isInteger(rawIndex) && rawIndex >= 0 && rawIndex < options.length) {
        correctAnswer = options[rawIndex];
      } else {
        throw new Error("invalid_questions");
      }
    }
    return {
      ...base,
      options,
      correctIndex: options.indexOf(correctAnswer),
      correctAnswer,
    };
  });
}

/// The creator fields the web form actually has: timer, essay grading mode,
/// cover. Visibility/password/shuffle have no web UI, so they are not
/// invented here. Values are validated, never trusted.
function quizCreatorFields(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): { timeLimit: number; essayGradingMode: string; coverUrl: string } {
  const rawTime = Number(body.time_limit ?? body.timeLimit ?? 0);
  if (!Number.isInteger(rawTime) || rawTime < 0 || rawTime > 86_400) {
    throw new Error("invalid_quiz");
  }
  const rawMode = boundedString(body.essay_grading_mode ?? body.essayGradingMode, 16).toLowerCase();
  if (rawMode && rawMode !== "manual" && rawMode !== "ai") throw new Error("invalid_quiz");
  const coverUrl = "cover_url" in body || "coverUrl" in body
    ? validatedQuizCoverUrl(context, appUid, body.cover_url ?? body.coverUrl)
    : "";
  return { timeLimit: rawTime, essayGradingMode: rawMode || "manual", coverUrl };
}

/// A quiz cover URL the app may point at: this project's public avatars
/// bucket under the caller's own quiz-cover prefix, where
/// quiz_cover_upload_url signs uploads. Empty clears the cover.
function validatedQuizCoverUrl(
  context: ServiceContext,
  appUid: string,
  raw: unknown,
): string {
  if (raw === null) return "";
  if (typeof raw !== "string") throw new Error("invalid_quiz_cover");
  const value = raw.trim();
  if (value === "") return "";
  if (value.length > MAX_PHOTO_LENGTH) throw new Error("invalid_quiz_cover");
  let parsed: URL;
  try {
    parsed = new URL(value);
  } catch {
    throw new Error("invalid_quiz_cover");
  }
  const base = new URL(context.supabaseUrl);
  if (parsed.protocol !== "https:" || parsed.host !== base.host) {
    throw new Error("invalid_quiz_cover");
  }
  const prefix = `/storage/v1/object/public/${PROFILE_IMAGE_BUCKET}/`;
  if (!parsed.pathname.startsWith(prefix)) throw new Error("invalid_quiz_cover");
  const path = decodeURIComponent(parsed.pathname.slice(prefix.length));
  const ownPath = new RegExp(`^covers/quiz-${escapeRegExp(appUid)}-[A-Za-z0-9][A-Za-z0-9._-]*$`);
  if (!ownPath.test(path) || path.includes("..")) throw new Error("invalid_quiz_cover");
  return value;
}

async function loadQuizDetails(
  context: ServiceContext,
  appUid: string,
  quizId: string,
  includeKey = false,
): Promise<Record<string, unknown>> {
  const baseSelect = "id, title, description, questions, category, time_limit, creator_name, total_plays, avg_rating, distribution_routing, creator_id, essay_grading_mode, classroom_id";
  // cover_url lands with the Depth-2 migration; probe once per call and
  // fall back to the base select until the owner applies it.
  const probe = await context.client.from("quizzes").select("cover_url").eq("id", quizId).limit(1);
  const select = probe.error ? baseSelect : `${baseSelect}, cover_url`;
  const result = await context.client
    .from("quizzes")
    .select(select)
    .eq("id", quizId)
    .limit(1);
  if (result.error) throw new Error("quiz_lookup_failed");
  const quiz = result.data?.[0] as Record<string, unknown> | undefined;
  if (!quiz) throw new Error("quiz_not_found");

  // Who may enter, the same rule as the database's quiz_can_enter
  // (answers cutover): a public, non-classroom quiz is open to any
  // member; anything else is its maker, an admin, or a member of its
  // classroom. This path reads with the service role, so this check is
  // the only gate — a classroom student could not open their class
  // quiz in the app before, and a private quiz must stay its maker's.
  const routing = boundedString(quiz.distribution_routing, 32) || "public";
  const classroomId = boundedString(quiz.classroom_id, 200);
  const isOwner = boundedString(quiz.creator_id, MAX_UID_LENGTH) === appUid;
  let mayEnter = (routing === "public" && !classroomId) || isOwner;
  if (!mayEnter && classroomId) {
    const [enrolled, classroom] = await Promise.all([
      context.client.from("classroom_students").select("student_id")
        .eq("class_id", classroomId).eq("student_id", appUid).limit(1),
      context.client.from("classrooms").select("created_by")
        .eq("id", classroomId).limit(1),
    ]);
    mayEnter = Boolean(enrolled.data?.length)
      || boundedString(classroom.data?.[0]?.created_by, MAX_UID_LENGTH) === appUid;
  }
  if (!mayEnter) {
    const me = await context.client.from("users").select("is_admin, is_suspended")
      .eq("uid", appUid).limit(1);
    mayEnter = me.data?.[0]?.is_admin === true && me.data?.[0]?.is_suspended !== true;
  }
  if (!mayEnter) throw new Error("quiz_not_found");

  const questions = Array.isArray(quiz.questions) ? quiz.questions.slice(0, MAX_QUESTIONS) : [];
  if (includeKey) {
    // The offline pack fallback, asked for explicitly by the owner of
    // the product (2026-12-20): entering a quiz pulls its questions
    // and answers onto the phone so it can be solved later or offline
    // and checked at once. The pack RPC is the primary door and merges
    // the private key; this fallback only runs when that RPC cannot
    // answer, and since the answers cutover the stored payload is
    // keyless, so the app keeps any pack it already holds instead of
    // overwriting it with this. The stored attempt is still graded
    // here when it syncs.
    return { ...quiz, questions };
  }
  // The key stays on the server on every other path: quiz_detail must
  // never carry correctIndex or correctAnswer. Instant feedback comes
  // from the entered quiz's pack or check_answer, and the answer
  // itself from the review payload.
  const stripped = questions.map((question) => {
    if (!question || typeof question !== "object" || Array.isArray(question)) return question;
    const clean = { ...(question as Record<string, unknown>) };
    delete clean.correctIndex;
    delete clean.correct_index;
    delete clean.correctAnswer;
    delete clean.correct_answer;
    delete clean.explanation;
    delete clean.answerExplanation;
    delete clean.answer_explanation;
    return clean;
  });
  return { ...quiz, questions: stripped };
}

async function loadPublicQuizzes(context: ServiceContext, body: Record<string, unknown>): Promise<Record<string, unknown>[]> {
  const search = boundedString(body.search, 120);
  const category = boundedString(body.category, MAX_CATEGORY_LENGTH);
  const tag = boundedString(body.tag, 60);
  const requestedLimit = Number(body.limit);
  const limit = Number.isInteger(requestedLimit) ? Math.min(Math.max(requestedLimit, 1), 40) : 20;
  const offset = boundedOffset(body);
  // cover_url / tags / ratings_count land with later migrations; probe once
  // per call and fall back to the base select until the owner applies them.
  const probe = await context.client.from("quizzes").select("cover_url, tags, ratings_count").limit(1);
  // question_count rides along so a card can print its question count;
  // without it every public card in the app read «0 سؤال».
  const select = probe.error
    ? "id, title, description, category, creator_id, creator_name, question_count, total_plays, avg_rating, created_at"
    : "id, title, description, category, creator_id, creator_name, question_count, total_plays, avg_rating, created_at, cover_url, tags, ratings_count";
  let query = context.client
    .from("quizzes")
    .select(select)
    .eq("distribution_routing", "public")
    // Unlisted rows (drafts, test rows) stay out of the app's public catalog.
    .eq("visibility", "public")
    .order("created_at", { ascending: false })
    .range(offset, offset + limit - 1);
  if (category) query = query.eq("category", category);
  if (tag && !probe.error) query = query.contains("tags", [tag]);
  if (search) {
    const needle = `%${escapeLike(search)}%`;
    query = query.or(`title.ilike.${needle},description.ilike.${needle},category.ilike.${needle}`);
  }
  const result = await query;
  if (result.error) throw new Error("public_quizzes_failed");
  const rows = (result.data ?? []) as Record<string, unknown>[];
  // Creator photo/handle for the card's creator door, one batch read. A
  // failed read leaves the fields empty; the card still opens the quiz.
  const creatorIds = [...new Set(rows.map((row) => boundedString(row.creator_id, MAX_UID_LENGTH)).filter(Boolean))];
  if (creatorIds.length > 0) {
    const creators = await context.client
      .from("users")
      .select("uid, photo_url, custom_id")
      .in("uid", creatorIds.slice(0, 40));
    if (!creators.error && Array.isArray(creators.data)) {
      const byId = new Map((creators.data as Record<string, unknown>[])
        .map((user) => [boundedString(user.uid, MAX_UID_LENGTH), user]));
      for (const row of rows) {
        const creator = byId.get(boundedString(row.creator_id, MAX_UID_LENGTH));
        row.creator_photo_url = creator ? boundedString(creator.photo_url, MAX_PHOTO_LENGTH) : "";
        row.creator_custom_id = creator ? boundedString(creator.custom_id, 64) : "";
      }
    }
  }
  return rows;
}

async function createQuiz(context: ServiceContext, appUid: string, claims: FirebaseClaims, body: Record<string, unknown>): Promise<Record<string, unknown>> {
  const title = boundedString(body.title, 160);
  const description = boundedString(body.description, MAX_DESCRIPTION_LENGTH);
  const category = boundedString(body.category, MAX_CATEGORY_LENGTH) || "عام";
  if (title.length < 2) throw new Error("invalid_quiz");
  const questions = normalizeQuestions(body.questions);
  const userResult = await context.client.from("users").select("name").eq("uid", appUid).limit(1);
  if (userResult.error || userResult.data?.length !== 1) throw new Error("profile_not_found");
  const creatorName = boundedString(userResult.data[0].name, MAX_NAME_LENGTH) || boundedString(claims.name, MAX_NAME_LENGTH) || "عضو QuizSpace";
  // Create-for-class: the web creator's destination picker. The class
  // must be the actor's own, checked here; the quiz then routes to the
  // classroom instead of the public catalog, and members get the same
  // inbox note an assigned quiz sends.
  const classroomId = boundedString(body.classroom_id, 200);
  const classroom = classroomId
    ? await requireClassroomCreator(context, appUid, classroomId)
    : null;
  const fields = quizCreatorFields(context, appUid, body);
  const quizId = `quiz-${crypto.randomUUID()}`;
  const row: Record<string, unknown> = {
    id: quizId,
    title,
    description,
    creator_id: appUid,
    creator_name: creatorName,
    questions,
    category,
    distribution_routing: classroom ? "classroom" : "public",
    classroom_id: classroom ? classroomId : null,
    time_limit: fields.timeLimit,
    essay_grading_mode: fields.essayGradingMode,
  };
  const select = "id, title, description, questions, category, time_limit, creator_name, total_plays, avg_rating, distribution_routing, creator_id, essay_grading_mode";
  let inserted = fields.coverUrl
    ? await context.client.from("quizzes").insert({ ...row, cover_url: fields.coverUrl })
      .select(`${select}, cover_url`).single()
    : await context.client.from("quizzes").insert(row).select(select).single();
  if (inserted.error && fields.coverUrl) {
    // The cover column lands with the Depth-2 migration; until the owner
    // applies it the quiz still publishes, just without its cover.
    inserted = await context.client.from("quizzes").insert(row).select(select).single();
  }
  if (inserted.error || !inserted.data) throw new Error("quiz_create_failed");
  if (classroom) {
    await notifyClassroomMembers(
      context,
      classroom,
      appUid,
      `اختبار جديد في ${boundedString(classroom.name, 120)}`,
      `${creatorName} نشر اختبار «${title.slice(0, 140)}» للفصل.`,
      creatorName,
    );
  }
  return inserted.data as Record<string, unknown>;
}

async function loadAdminOverview(context: ServiceContext, appUid: string): Promise<Record<string, number>> {
  await requireAdmin(context, appUid);
  const [users, quizzes, completions] = await Promise.all([
    context.client.from("users").select("uid", { count: "exact", head: true }),
    context.client.from("quizzes").select("id", { count: "exact", head: true }),
    context.client.from("completions").select("id", { count: "exact", head: true }),
  ]);
  if (users.error || quizzes.error || completions.error) throw new Error("admin_overview_failed");
  return { users: users.count ?? 0, quizzes: quizzes.count ?? 0, completions: completions.count ?? 0 };
}

async function loadNotificationPreferences(context: ServiceContext, appUid: string): Promise<Record<string, boolean>> {
  const result = await context.client.from("user_notification_preferences").select("email_alerts, rank_updates, weekly_reports, push_enabled").eq("user_id", appUid).maybeSingle();
  if (result.error) throw new Error("notification_preferences_failed");
  const row = (result.data ?? {}) as Record<string, unknown>;
  return {
    email_alerts: row.email_alerts !== false,
    rank_updates: row.rank_updates !== false,
    weekly_reports: row.weekly_reports === true,
    push_enabled: row.push_enabled !== false,
  };
}

async function updateNotificationPreferences(context: ServiceContext, appUid: string, body: Record<string, unknown>): Promise<Record<string, boolean>> {
  const value = (key: string, fallback: boolean): boolean => typeof body[key] === "boolean" ? body[key] as boolean : fallback;
  const preferences = {
    user_id: appUid,
    email_alerts: value("email_alerts", true),
    rank_updates: value("rank_updates", true),
    weekly_reports: value("weekly_reports", false),
    push_enabled: value("push_enabled", true),
    updated_at: new Date().toISOString(),
  };
  const result = await context.client.from("user_notification_preferences").upsert(preferences, { onConflict: "user_id" }).select("email_alerts, rank_updates, weekly_reports, push_enabled").limit(1);
  if (result.error || result.data?.length !== 1) throw new Error("notification_preferences_failed");
  return result.data[0] as Record<string, boolean>;
}

const MAX_DEVICE_TOKEN_LENGTH = 4096;

/// The app never holds a Supabase session: every call arrives with a Firebase
/// ID token, so the device token is written here, on the resolved app uid,
/// rather than from the client.
async function registerDeviceToken(context: ServiceContext, appUid: string, body: Record<string, unknown>): Promise<Record<string, unknown>> {
  const token = boundedString(body.token, MAX_DEVICE_TOKEN_LENGTH);
  if (token.length < 20) throw new Error("device_token_invalid");
  const platform = boundedString(body.platform, 16) || "android";
  const appVersion = boundedString(body.app_version, 32) || null;
  const result = await context.client
    .from("device_tokens")
    .upsert(
      { user_id: appUid, token, platform, app_version: appVersion, last_seen_at: new Date().toISOString() },
      { onConflict: "token" },
    )
    .select("id")
    .limit(1);
  if (result.error || !result.data?.length) throw new Error("device_token_register_failed");
  return { registered: true, id: (result.data[0] as Record<string, unknown>).id };
}

async function unregisterDeviceToken(context: ServiceContext, appUid: string, body: Record<string, unknown>): Promise<Record<string, unknown>> {
  const token = boundedString(body.token, MAX_DEVICE_TOKEN_LENGTH);
  if (token.length < 20) throw new Error("device_token_invalid");
  const result = await context.client.from("device_tokens").delete().eq("token", token).eq("user_id", appUid);
  if (result.error) throw new Error("device_token_unregister_failed");
  return { unregistered: true };
}

/// Bookmarks: the web's `bookmarks` table (db.ts getBookmarkedQuizIds /
/// addBookmark / removeBookmark), read and written here on the resolved app
/// uid. The service role bypasses RLS, so every query below is scoped by
/// `user_id = appUid` explicitly — that scoping is the authorization, the
/// same guarantee the web gets from its own-row policies.
async function loadBookmarks(context: ServiceContext, appUid: string): Promise<Record<string, unknown>> {
  const saved = await context.client
    .from("bookmarks")
    .select("quiz_id, created_at")
    .eq("user_id", appUid)
    .order("created_at", { ascending: false })
    .limit(100);
  if (saved.error) throw new Error("bookmarks_failed");
  const rows = (saved.data ?? []) as Record<string, unknown>[];
  const quizIds = rows.map((row) => boundedString(row.quiz_id, MAX_QUIZ_ID_LENGTH)).filter(Boolean);
  const quizzesById = new Map<string, Record<string, unknown>>();
  if (quizIds.length > 0) {
    const quizzes = await context.client
      .from("quizzes")
      .select("id, title, description, category, creator_id, creator_name, total_plays, avg_rating, time_limit, created_at, distribution_routing")
      .in("id", quizIds);
    if (quizzes.error) throw new Error("bookmarks_failed");
    for (const quiz of (quizzes.data ?? []) as Record<string, unknown>[]) {
      // The web list intersects bookmarks with the public catalog, so a quiz
      // that went private disappears from it. Same rule here: public, or the
      // member's own — never another member's private quiz by title.
      if (quiz.distribution_routing !== "public" && quiz.creator_id !== appUid) continue;
      const { distribution_routing: _routing, ...visible } = quiz;
      quizzesById.set(boundedString(quiz.id, MAX_QUIZ_ID_LENGTH), visible);
    }
  }
  return {
    quiz_ids: quizIds,
    bookmarks: rows.map((row) => {
      const quizId = boundedString(row.quiz_id, MAX_QUIZ_ID_LENGTH);
      return {
        quiz_id: quizId,
        saved_at: row.created_at ?? null,
        // Null only when the saved row outlived its quiz; the app keeps the
        // row visible so the member can remove it.
        quiz: quizzesById.get(quizId) ?? null,
      };
    }),
  };
}

async function addBookmark(context: ServiceContext, appUid: string, body: Record<string, unknown>): Promise<Record<string, unknown>> {
  const quizId = boundedString(body.quiz_id, MAX_QUIZ_ID_LENGTH);
  if (!quizId) throw new Error("bookmark_quiz_missing");
  // A bookmark must point at a real quiz. The foreign key would refuse a
  // ghost id anyway; checking first turns that into an honest 404 instead
  // of a generic failure.
  const quiz = await context.client.from("quizzes").select("id").eq("id", quizId).limit(1);
  if (quiz.error) throw new Error("bookmarks_failed");
  if (!quiz.data?.length) throw new Error("bookmark_quiz_not_found");
  const inserted = await context.client
    .from("bookmarks")
    .insert({ id: crypto.randomUUID(), user_id: appUid, quiz_id: quizId });
  // 23505 is the unique (user_id, quiz_id) pair: already saved is success,
  // exactly as the web's addBookmark treats it.
  if (inserted.error && inserted.error.code !== "23505") throw new Error("bookmarks_failed");
  return { bookmarked: true, quiz_id: quizId };
}

async function removeBookmark(context: ServiceContext, appUid: string, body: Record<string, unknown>): Promise<Record<string, unknown>> {
  const quizId = boundedString(body.quiz_id, MAX_QUIZ_ID_LENGTH);
  if (!quizId) throw new Error("bookmark_quiz_missing");
  const removed = await context.client
    .from("bookmarks")
    .delete()
    .eq("user_id", appUid)
    .eq("quiz_id", quizId)
    .select("quiz_id");
  if (removed.error) throw new Error("bookmarks_failed");
  return { bookmarked: false, quiz_id: quizId, removed: (removed.data?.length ?? 0) > 0 };
}

/// Notifications inbox: the web centre's own queries (NotificationCenter.tsx)
/// on the resolved app uid — list newest first, mark read, mark all, and a
/// real delete on dismiss. The web deletes through the
/// dismiss_own_notification RPC because authenticated has no DELETE policy;
/// here the service role deletes the same row with the same own-row scope
/// (`id` + `user_id = appUid`), so the guarantee is identical without an
/// auth.uid() the service role does not have. Admin-only rows
/// (type = 'admin_alert') never reach a non-admin, as on the web.
async function notificationScope(context: ServiceContext, appUid: string): Promise<boolean> {
  const admin = await context.client.from("users").select("is_admin, is_suspended").eq("uid", appUid).limit(1);
  if (admin.error) throw new Error("notifications_failed");
  return admin.data?.[0]?.is_admin === true && admin.data?.[0]?.is_suspended !== true;
}

async function loadNotifications(context: ServiceContext, appUid: string, body: Record<string, unknown>): Promise<Record<string, unknown>> {
  const requested = Number(body.limit);
  const limit = Number.isInteger(requested) ? Math.min(Math.max(requested, 1), 50) : 50;
  const offset = boundedOffset(body);
  const isAdmin = await notificationScope(context, appUid);
  let listQuery = context.client
    .from("notifications")
    .select("id, title, body, type, sender_name, is_read, created_at, link, resource_type, resource_id")
    .eq("user_id", appUid)
    .order("created_at", { ascending: false })
    .range(offset, offset + limit - 1);
  let countQuery = context.client
    .from("notifications")
    .select("id", { count: "exact", head: true })
    .eq("user_id", appUid)
    .eq("is_read", false);
  if (!isAdmin) {
    listQuery = listQuery.or("type.is.null,type.neq.admin_alert");
    countQuery = countQuery.or("type.is.null,type.neq.admin_alert");
  }
  const [list, count] = await Promise.all([listQuery, countQuery]);
  if (list.error || count.error) throw new Error("notifications_failed");
  return { notifications: list.data ?? [], unread_count: count.count ?? 0 };
}

async function loadUnreadNotificationCount(context: ServiceContext, appUid: string): Promise<Record<string, unknown>> {
  const isAdmin = await notificationScope(context, appUid);
  let query = context.client
    .from("notifications")
    .select("id", { count: "exact", head: true })
    .eq("user_id", appUid)
    .eq("is_read", false);
  if (!isAdmin) query = query.or("type.is.null,type.neq.admin_alert");
  const result = await query;
  if (result.error) throw new Error("notifications_failed");
  return { unread_count: result.count ?? 0 };
}

async function markNotificationRead(context: ServiceContext, appUid: string, body: Record<string, unknown>): Promise<Record<string, unknown>> {
  const id = boundedString(body.notification_id, MAX_QUIZ_ID_LENGTH);
  if (!id) throw new Error("notification_missing");
  const updated = await context.client
    .from("notifications")
    .update({ is_read: true })
    .eq("id", id)
    .eq("user_id", appUid)
    .select("id");
  if (updated.error) throw new Error("notifications_failed");
  return { updated: (updated.data?.length ?? 0) > 0 };
}

async function markAllNotificationsRead(context: ServiceContext, appUid: string): Promise<Record<string, unknown>> {
  const updated = await context.client
    .from("notifications")
    .update({ is_read: true })
    .eq("user_id", appUid)
    .eq("is_read", false)
    .select("id");
  if (updated.error) throw new Error("notifications_failed");
  return { updated: updated.data?.length ?? 0 };
}

async function dismissNotification(context: ServiceContext, appUid: string, body: Record<string, unknown>): Promise<Record<string, unknown>> {
  const id = boundedString(body.notification_id, MAX_QUIZ_ID_LENGTH);
  if (!id) throw new Error("notification_missing");
  const removed = await context.client
    .from("notifications")
    .delete()
    .eq("id", id)
    .eq("user_id", appUid)
    .select("id");
  if (removed.error) throw new Error("notifications_failed");
  return { dismissed: (removed.data?.length ?? 0) > 0 };
}

function escapeRegExp(value: string): string {
  return value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

/// A profile image URL the app may point at: this project's public avatars
/// bucket, under the caller's own prefix, exactly where the web uploads
/// (`avatars/<uid>/…` for the photo, `covers/<uid>_…` for the cover). An
/// empty value clears the image. Anything else — another member's folder,
/// another bucket, another host — is refused, so the profile can never be
/// pointed at an image this account did not upload.
/// The web's preset catalogs, as paths on the site origin
/// (src/constants/profileAssets.ts AVATAR_PRESETS; public/covers/* for the
/// cover gallery the profile page's contract guard names). A preset is a
/// shared asset, not an upload, so the own-prefix rule below would refuse
/// every one of them; these exact paths are the exception, and only for
/// their own kind. The app's catalog (lib/models/parity_depth3b_models.dart)
/// carries the same list — change both together.
/// Handles nobody may claim: routes, roles and the product's own names.
const RESERVED_HANDLES = new Set([
  "admin", "administrator", "support", "quizspace", "quiz_space", "cosmo",
  "system", "root", "null", "undefined", "profile", "explore", "settings",
  "login", "register", "official", "moderator", "staff", "help",
]);

const AVATAR_PRESET_PATHS = new Set([
  "clean-assets-replacement/avatar-robotics-student.webp",
  "clean-assets-replacement/girl-pottery-transparent.webp",
  "clean-assets-replacement/avatar-music-student.webp",
  "clean-assets-replacement/girl-dance-transparent.webp",
  "clean-assets-replacement/boy-photography-transparent.webp",
  "clean-assets-replacement/girl-cycling-transparent.webp",
  "clean-assets-replacement/avatar-girl-robotics-v2.webp",
  "clean-assets-replacement/avatar-boy-football-analyst-v2.webp",
  "clean-assets-replacement/avatar-girl-design-artist-v2.webp",
  "clean-assets-replacement/avatar-boy-music-walker-v2.webp",
  "clean-assets-replacement/avatar-girl-astronomy-v2.webp",
  "clean-assets-replacement/avatar-boy-chess-strategist-v3.webp",
  "clean-assets-replacement/avatar-girl-basketball-scientist-v3.webp",
  "clean-assets-replacement/avatar-boy-photo-journalist-v3.webp",
  "clean-assets-replacement/avatar-girl-cyclist-coder-v3.webp",
  "clean-assets-replacement/svg-avatars/svg-boy-astronaut.svg",
  "clean-assets-replacement/svg-avatars/svg-boy-king.svg",
  "clean-assets-replacement/svg-avatars/svg-boy-ninja.svg",
  "clean-assets-replacement/svg-avatars/svg-boy-wizard.svg",
  "clean-assets-replacement/svg-avatars/svg-boy-robot.svg",
  "clean-assets-replacement/svg-avatars/svg-girl-queen.svg",
  "clean-assets-replacement/svg-avatars/svg-girl-star.svg",
  "clean-assets-replacement/svg-avatars/svg-girl-butterfly.svg",
]);
const COVER_PRESET_PATHS = new Set([
  "covers/profile-cover-1.webp",
  "covers/profile-cover-2.webp",
  "covers/profile-cover-3.webp",
  "covers/profile-cover-4.webp",
  "covers/profile-cover-5.webp",
  "covers/profile-cover-6.webp",
  "covers/profile-cover-coding.webp",
  "covers/profile-cover-education.webp",
  "covers/profile-cover-gaming.webp",
  "covers/profile-cover-girl.webp",
  "covers/profile-cover-music.webp",
  "covers/profile-cover-nature.webp",
  "covers/profile-cover-sport.webp",
  "covers/profile-cover-youth.webp",
]);

function validatedProfileImageUrl(
  context: ServiceContext,
  appUid: string,
  kind: "avatar" | "cover",
  raw: unknown,
): string {
  if (raw === null) return "";
  if (typeof raw !== "string") throw new Error("invalid_profile_image");
  const value = raw.trim();
  if (value === "") return "";
  if (value.length > MAX_PHOTO_LENGTH) throw new Error("invalid_profile_image");
  // A catalog preset, sent as the site-relative path the web stores or as
  // the absolute site URL the app sends. Stored absolute so every reader
  // (web included) resolves it without a base.
  const presetPaths = kind === "avatar" ? AVATAR_PRESET_PATHS : COVER_PRESET_PATHS;
  const relative = value.replace(/^\//, "");
  if (presetPaths.has(relative)) return `https://quiz-space.live/${relative}`;
  try {
    const asUrl = new URL(value);
    if (
      asUrl.protocol === "https:" &&
      (asUrl.host === "quiz-space.live" || asUrl.host === "www.quiz-space.live") &&
      presetPaths.has(asUrl.pathname.replace(/^\//, ""))
    ) {
      return `https://quiz-space.live/${asUrl.pathname.replace(/^\//, "")}`;
    }
  } catch {
    // Not a URL at all; the own-upload checks below refuse it.
  }
  let parsed: URL;
  try {
    parsed = new URL(value);
  } catch {
    throw new Error("invalid_profile_image");
  }
  const base = new URL(context.supabaseUrl);
  if (parsed.protocol !== "https:" || parsed.host !== base.host) {
    throw new Error("invalid_profile_image");
  }
  const prefix = `/storage/v1/object/public/${PROFILE_IMAGE_BUCKET}/`;
  if (!parsed.pathname.startsWith(prefix)) throw new Error("invalid_profile_image");
  const path = decodeURIComponent(parsed.pathname.slice(prefix.length));
  const uid = escapeRegExp(appUid);
  const ownPath = kind === "avatar"
    ? new RegExp(`^avatars/${uid}/[A-Za-z0-9][A-Za-z0-9._-]*$`)
    : new RegExp(`^covers/${uid}_[A-Za-z0-9][A-Za-z0-9._-]*$`);
  if (!ownPath.test(path) || path.includes("..")) {
    throw new Error("invalid_profile_image");
  }
  return value;
}

/// Equips or unequips a frame through the database's own rule. The web's
/// `activate_reward_frame` checks ownership (active inventory, rentals not
/// expired, the two free frames exempt) and sets the guard flag the users
/// trigger requires; the `_for` wrapper runs that same body for the uid
/// this function resolved from the Firebase token. A direct update here
/// would be refused by the trigger — by design.
async function setActiveFrame(
  context: ServiceContext,
  appUid: string,
  frameId: string,
): Promise<void> {
  const result = frameId === ""
    ? await context.client.rpc("deactivate_reward_frame_for", { p_actor_uid: appUid })
    : await context.client.rpc("activate_reward_frame_for", {
      p_actor_uid: appUid,
      p_item_id: frameId,
    });
  if (!result.error) return;
  const message = result.error.message || "";
  if (message.includes("You do not own this frame")) throw new Error("frame_not_owned");
  if (message.includes("Invalid frame selection")) throw new Error("invalid_frame");
  // The migration that adds the _for wrappers has not been applied yet.
  // The frame simply does not change; say so instead of failing obscurely.
  if (
    message.includes("activate_reward_frame_for") ||
    message.includes("deactivate_reward_frame_for") ||
    message.includes("Could not find the function")
  ) {
    throw new Error("frame_equip_unavailable");
  }
  throw new Error("profile_update_failed");
}

/// Same door for the quiz-card frame: `activate_reward_quiz_frame` decides
/// (aurora/cyber/crystal need an active membership; electric/solar need
/// owned, unexpired inventory or an included-frame claim) and sets the
/// guard flag `users_verify_active_quiz_frame` requires. The app equips
/// through the `_for` wrapper for the Firebase-resolved uid; a direct
/// update would be refused by the trigger — by design.
async function setActiveQuizFrame(
  context: ServiceContext,
  appUid: string,
  frameId: string,
): Promise<void> {
  const result = frameId === ""
    ? await context.client.rpc("deactivate_reward_quiz_frame_for", { p_actor_uid: appUid })
    : await context.client.rpc("activate_reward_quiz_frame_for", {
      p_actor_uid: appUid,
      p_item_id: frameId,
    });
  if (!result.error) return;
  const message = result.error.message || "";
  if (message.includes("requires an active membership")) throw new Error("quiz_frame_premium");
  if (message.includes("Purchase or claim")) throw new Error("quiz_frame_not_owned");
  if (message.includes("Invalid quiz-card frame")) throw new Error("invalid_quiz_frame");
  if (
    message.includes("activate_reward_quiz_frame_for") ||
    message.includes("deactivate_reward_quiz_frame_for") ||
    message.includes("Could not find the function")
  ) {
    throw new Error("frame_equip_unavailable");
  }
  throw new Error("profile_update_failed");
}

/// Partial profile update. Only the fields present in the body change, so
/// an old app version sending name/bio/location keeps working exactly as
/// before, and a frame equip does not have to resend the name. Image URLs
/// and the frame are validated server-side; the name, when sent, must
/// still be a name.
/// The web encodes social-stats visibility inside users.location as a
/// `social:visible|hidden` chunk (src/lib/profileLocation.ts). The app sends
/// a boolean; the marker is rewritten here so both platforms read one truth
/// and the rest of the location payload (bg:, cover:, …) survives untouched.
function writeSocialVisibility(location: string, visible: boolean): string {
  const next = `social:${visible ? "visible" : "hidden"}`;
  const marker = /(^|\|\|)social:(?:visible|hidden|on|off|private)(?=\|\||$)/;
  if (marker.test(location)) return location.replace(marker, (_m, prefix: string) => `${prefix}${next}`);
  return `${location}${location && !location.endsWith("||") ? "||" : ""}${next}`;
}

/// The web packs cover/background/social markers into users.location as
/// `key:value` chunks after the display text. The app edits the display
/// text only, so saving it must carry the stored markers over instead of
/// wiping the member's web customization.
function mergeLocationMarkers(display: string, stored: string): string {
  const markerKeys = ["bg:", "custombg:", "covertext:", "cover:", "lanyard:", "social:", "github:", "country:"];
  const kept = stored.split("||").map((chunk) => chunk.trim()).filter((chunk) =>
    markerKeys.some((key) => chunk.toLowerCase().startsWith(key))
    && !display.split("||").some((part) =>
      part.trim().toLowerCase().startsWith(chunk.split(":")[0].toLowerCase() + ":")));
  const base = display.trim();
  if (kept.length === 0) return base;
  return `${base}${base ? "||" : ""}${kept.join("||")}`;
}

function readSocialVisibility(location: string): boolean {
  const chunk = location.split("||").find((part) => part.startsWith("social:"));
  const value = chunk?.slice("social:".length).trim().toLowerCase() ?? "";
  return !(value === "hidden" || value === "off" || value === "private");
}

async function updateProfile(context: ServiceContext, appUid: string, body: Record<string, unknown>): Promise<Record<string, unknown>> {
  const patch: Record<string, unknown> = {};
  if ("name" in body) {
    const name = boundedString(body.name, MAX_NAME_LENGTH);
    if (name.length < 1) throw new Error("invalid_profile");
    patch.name = name;
  }
  if ("bio" in body) patch.bio = boundedString(body.bio, 2_000);
  if ("custom_id" in body) {
    // The @handle: the web's alphabet (lowercase letters, digits, _),
    // stored lowercase exactly as the web saves it. Empty clears it.
    // Uniqueness is checked here case-insensitively and backstopped by
    // the users.custom_id UNIQUE constraint (+ the lower() index the
    // Depth-3B migration adds when the data allows it).
    if (body.custom_id !== null && typeof body.custom_id !== "string") {
      throw new Error("handle_invalid");
    }
    const handle = boundedString(body.custom_id, 64).replace(/^@/, "").toLowerCase();
    if (handle === "") {
      patch.custom_id = null;
    } else {
      if (!/^[a-z0-9_]{3,24}$/.test(handle) || RESERVED_HANDLES.has(handle)) {
        // The handle already on the account is exempt (legacy short or
        // reserved values in use before the rule): resending it unchanged
        // while saving other fields must not lock its owner out. The DB
        // trigger judges changes only, the same way.
        const current = await context.client
          .from("users")
          .select("custom_id")
          .eq("uid", appUid)
          .limit(1);
        const stored = current.data?.[0]?.custom_id;
        if (typeof stored !== "string" || stored.toLowerCase() !== handle) {
          throw new Error("handle_invalid");
        }
      }
      const clash = await context.client
        .from("users")
        .select("uid")
        .ilike("custom_id", escapeLike(handle))
        .neq("uid", appUid)
        .limit(1);
      if (clash.error) throw new Error("profile_update_failed");
      if (clash.data && clash.data.length > 0) throw new Error("handle_taken");
      patch.custom_id = handle;
    }
  }
  if ("location" in body) patch.location = boundedString(body.location, 500);
  if ("photo_url" in body) {
    patch.photo_url = validatedProfileImageUrl(context, appUid, "avatar", body.photo_url);
  }
  if ("cover_url" in body) {
    patch.cover_url = validatedProfileImageUrl(context, appUid, "cover", body.cover_url);
  }
  // The onboarding fields the web saves through saveUserProfile
  // (users.gender / birthdate / onboarded). Validated to the web's values;
  // an empty gender/birthdate clears it, onboarded only ever turns true
  // from the app (un-onboarding an account is not a member action).
  if ("gender" in body) {
    const gender = boundedString(body.gender, 16).toLowerCase();
    if (gender && gender !== "male" && gender !== "female") throw new Error("invalid_profile");
    patch.gender = gender || null;
  }
  if ("birthdate" in body) {
    const birthdate = boundedString(body.birthdate, 10);
    if (birthdate) {
      const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(birthdate);
      const parsed = match ? new Date(`${birthdate}T00:00:00Z`) : null;
      if (!match || !parsed || Number.isNaN(parsed.getTime())
        || parsed.toISOString().slice(0, 10) !== birthdate
        || parsed.getTime() > Date.now()
        || Number(match[1]) < 1900) {
        throw new Error("invalid_profile");
      }
    }
    patch.birthdate = birthdate || null;
  }
  if ("onboarded" in body) {
    if (typeof body.onboarded !== "boolean") throw new Error("invalid_profile");
    if (body.onboarded) patch.onboarded = true;
  }
  if ("location" in body || "social_visible" in body) {
    if ("social_visible" in body && typeof body.social_visible !== "boolean") {
      throw new Error("invalid_profile");
    }
    const current = await context.client.from("users").select("location").eq("uid", appUid).limit(1);
    if (current.error || current.data?.length !== 1) throw new Error("profile_update_failed");
    const stored = boundedString(current.data[0].location, 500);
    const display = typeof patch.location === "string"
      ? patch.location
      : stored.split("||")[0]?.trim() ?? "";
    let merged = mergeLocationMarkers(display, stored);
    if ("social_visible" in body) {
      merged = writeSocialVisibility(merged, body.social_visible as boolean);
    }
    patch.location = merged;
  }
  const frameSent = "active_frame_id" in body;
  const frameId = frameSent
    ? (body.active_frame_id === null ? "" : boundedString(body.active_frame_id, MAX_FRAME_ID_LENGTH))
    : null;
  if (frameSent && body.active_frame_id !== null && typeof body.active_frame_id !== "string") {
    throw new Error("invalid_frame");
  }
  const quizFrameSent = "active_quiz_frame_id" in body;
  const quizFrameId = quizFrameSent
    ? (body.active_quiz_frame_id === null ? "" : boundedString(body.active_quiz_frame_id, MAX_FRAME_ID_LENGTH))
    : null;
  if (quizFrameSent && body.active_quiz_frame_id !== null && typeof body.active_quiz_frame_id !== "string") {
    throw new Error("invalid_quiz_frame");
  }
  if (Object.keys(patch).length === 0 && !frameSent && !quizFrameSent) throw new Error("invalid_profile");

  // The frames go first: if the account may not wear one, nothing else in
  // the patch is saved either, so a refused equip never half-applies.
  if (frameSent) await setActiveFrame(context, appUid, frameId ?? "");
  if (quizFrameSent) await setActiveQuizFrame(context, appUid, quizFrameId ?? "");

  const select = "uid, custom_id, name, bio, location, photo_url, cover_url, active_frame_id, active_quiz_frame_id, is_premium, is_founder, xp, gender, birthdate, onboarded, active_verification_badge_id";
  const withSocial = (row: Record<string, unknown>): Record<string, unknown> => ({
    ...row,
    social_visible: readSocialVisibility(boundedString(row.location, 500)),
  });
  if (Object.keys(patch).length > 0) {
    const updated = await context.client
      .from("users")
      .update({ ...patch, updated_at: new Date().toISOString() })
      .eq("uid", appUid)
      .select(select)
      .limit(1);
    if (updated.error) {
      // A raced handle claim lands on the UNIQUE constraint.
      if (updated.error.code === "23505" && "custom_id" in patch) {
        throw new Error("handle_taken");
      }
      throw new Error("profile_update_failed");
    }
    if (updated.data?.length !== 1) throw new Error("profile_update_failed");
    return withSocial(updated.data[0] as Record<string, unknown>);
  }

  const current = await context.client
    .from("users")
    .select(select)
    .eq("uid", appUid)
    .limit(1);
  if (current.error || current.data?.length !== 1) throw new Error("profile_update_failed");
  return withSocial(current.data[0] as Record<string, unknown>);
}

/// A signed upload slot for one profile image, mirroring the extraction
/// pattern: the app has no Supabase session, so the server checks the
/// kind, the image type and the prepared-size cap, and signs one path
/// under the caller's own prefix. The filename carries a timestamp so a
/// new photo is a new URL and no cache ever serves the old one.
async function profileImageUploadUrl(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const kind = boundedString(body.kind, 16);
  if (kind !== "avatar" && kind !== "cover") throw new Error("invalid_profile_image_kind");
  const mimeType = boundedString(body.mime_type, 120).toLowerCase();
  const extension = PROFILE_IMAGE_MIME_TYPES.get(mimeType);
  if (!extension) throw new Error("unsupported_profile_image_type");
  const maxBytes = kind === "avatar" ? MAX_AVATAR_BYTES : MAX_COVER_BYTES;
  const byteSize = Number(body.byte_size);
  if (!Number.isInteger(byteSize) || byteSize <= 0 || byteSize > maxBytes) {
    throw new Error("profile_image_too_large");
  }
  const stamp = Date.now();
  const path = kind === "avatar"
    ? `avatars/${appUid}/profile_${stamp}.${extension}`
    : `covers/${appUid}_${stamp}.${extension}`;
  const signed = await context.client.storage
    .from(PROFILE_IMAGE_BUCKET)
    .createSignedUploadUrl(path);
  if (signed.error || !signed.data) throw new Error("upload_url_failed");
  return {
    kind,
    path,
    signed_url: signed.data.signedUrl,
    public_url: `${context.supabaseUrl}/storage/v1/object/public/${PROFILE_IMAGE_BUCKET}/${path}`,
    bucket: PROFILE_IMAGE_BUCKET,
    max_bytes: maxBytes,
  };
}

async function submitQuizAttempt(context: ServiceContext, appUid: string, claims: FirebaseClaims, body: Record<string, unknown>): Promise<Record<string, unknown>> {
  const quizId = boundedString(body.quiz_id, MAX_QUIZ_ID_LENGTH);
  const rawAnswers = body.answers;
  if (!quizId || !Array.isArray(rawAnswers) || rawAnswers.length > MAX_ANSWERS) throw new Error("invalid_attempt");

  const quiz = await loadQuizDetails(context, appUid, quizId);
  const questions = Array.isArray(quiz.questions) ? quiz.questions : [];
  if (questions.length < 1 || questions.length > MAX_QUESTIONS || rawAnswers.length !== questions.length) {
    throw new Error("invalid_attempt");
  }

  // The mobile client may send an option index or the selected option text.
  // Normalize to indexes here; the database grades them against private keys.
  const answers = questions.map((rawQuestion, index) => {
    if (!rawQuestion || typeof rawQuestion !== "object" || Array.isArray(rawQuestion)) throw new Error("invalid_attempt");
    const question = rawQuestion as Record<string, unknown>;
    const options = Array.isArray(question.options)
      ? question.options.map((item) => boundedString(item, MAX_OPTION_LENGTH))
      : [];
    const submitted = rawAnswers[index];
    if (submitted === null || submitted === undefined || submitted === "") return null;
    // A written answer is not an option pick: it travels in essay_answers
    // and the objective scorer sees no pick for this question. Without this
    // the essay text fell through to the option lookup and the whole
    // attempt was refused as invalid.
    if (boundedString(question.type, 16).toLowerCase() === "essay") return null;

    if (typeof submitted === "number" && Number.isInteger(submitted)) {
      if (submitted < 0 || submitted >= options.length) throw new Error("invalid_attempt");
      return submitted;
    }

    const answerText = boundedString(submitted, MAX_OPTION_LENGTH);
    const answerIndex = options.indexOf(answerText);
    if (answerIndex < 0) throw new Error("invalid_attempt");
    return answerIndex;
  });

  const userResult = await context.client.from("users").select("name").eq("uid", appUid).limit(1);
  if (userResult.error || userResult.data?.length !== 1) throw new Error("profile_not_found");
  const takerName = boundedString(userResult.data[0].name, MAX_NAME_LENGTH)
    || boundedString(claims.name, MAX_NAME_LENGTH)
    || "عضو QuizSpace";
  const ratingValue = body.rating == null || body.rating === "" ? null : Number(body.rating);
  const rating = ratingValue !== null && Number.isInteger(ratingValue) && ratingValue >= 1 && ratingValue <= 5
    ? ratingValue
    : null;
  const feedback = boundedString(body.feedback, MAX_FEEDBACK_LENGTH);
  // The RPC is idempotent on this key, so a retried save of one attempt returns
  // the completion already stored instead of writing a second one. A key that is
  // not usable is dropped rather than rejected: the save itself must still land.
  const rawAttemptKey = typeof body.client_attempt_key === "string" ? body.client_attempt_key.trim() : "";
  const clientAttemptKey = rawAttemptKey.length >= 8 && rawAttemptKey.length <= MAX_ATTEMPT_KEY_LENGTH
    ? rawAttemptKey
    : null;

  // The written answers on this attempt, keyed by question position. The
  // scoring function does not take them, so they are recorded on the completion
  // it creates, which is where the site's review reads them from.
  const rawEssays = body.essay_answers;
  const essayAnswers: Record<string, string> = {};
  if (rawEssays && typeof rawEssays === "object" && !Array.isArray(rawEssays)) {
    for (const [key, value] of Object.entries(rawEssays as Record<string, unknown>)) {
      const position = Number(key);
      if (!Number.isInteger(position) || position < 0 || position > MAX_ANSWERS) continue;
      const text = boundedString(value, MAX_OPTION_LENGTH * 40);
      if (text) essayAnswers[String(position)] = text;
    }
  }

  const result = await context.client.rpc("submit_mobile_quiz_attempt_v2", {
    p_quiz_id: quizId,
    p_taker_id: appUid,
    p_taker_name: takerName,
    p_answers: answers,
    p_rating: rating,
    p_feedback: feedback,
    p_client_attempt_key: clientAttemptKey,
  });
  if (result.error || !result.data) throw new Error("attempt_save_failed");
  const row = Array.isArray(result.data) ? result.data[0] : result.data;
  const saved = typeof row === "object" && row !== null ? row as Record<string, unknown> : { total_questions: questions.length };
  // The error bank is written server-side from the stored attempt's own
  // review, so no answer key ever round-trips through the phone. Best
  // effort: a missing migration or a refused review never fails the save.
  // xp_awarded is 0 on an idempotent repeat, which is how a retried save
  // avoids counting the same mistakes twice.
  if (Number(saved.xp_awarded ?? 1) !== 0) {
    await recordErrorBankAfterSubmit(context, appUid, quiz, answers).catch((error) => {
      console.error("error_bank_record_failed", error instanceof Error ? error.message : "unknown");
    });
  }
  if (Object.keys(essayAnswers).length > 0) {
    const completionId = boundedString(saved.id, MAX_QUIZ_ID_LENGTH);
    if (completionId) {
      const stored = await context.client.rpc("mobile_attempt_set_essays", {
        p_completion_id: completionId,
        p_taker_id: appUid,
        p_essay_answers: essayAnswers,
      });
      // The attempt is already stored, so a failure here must not fail the
      // save: the app is told the written answer did not land, and the review
      // will show that question as having no answer, which is the truth.
      if (stored.error) {
        console.error("essay_save_failed", stored.error.message);
        return { ...saved, essays_stored: false };
      }
    }
  }
  return saved;
}

async function loadQuizTakers(context: ServiceContext, appUid: string, quizId: string): Promise<unknown[]> {
  const quiz = await context.client
    .from("quizzes")
    .select("id")
    .eq("id", quizId)
    .eq("creator_id", appUid)
    .limit(1);
  if (quiz.error) throw new Error("quiz_lookup_failed");
  if (quiz.data?.length !== 1) throw new Error("quiz_not_owned");

  // Not get_quiz_takers_unique: that RPC gates on auth.uid() being the
  // creator, and this function reads with the service role, where
  // auth.uid() is null — so it refused every call and the app's takers
  // sheet always failed. Ownership is already proven above; aggregate
  // the same rows the RPC would (member completions + guest attempts,
  // one row per solver: best score, attempt count, last attempt).
  const [memberRows, guestRows] = await Promise.all([
    context.client
      .from("completions")
      .select("taker_id, taker_name, score, total_questions, created_at")
      .eq("quiz_id", quizId)
      .order("created_at", { ascending: false })
      .limit(10000),
    context.client
      .from("guest_quiz_attempts")
      .select("guest_id, guest_name, score, total_questions, created_at")
      .eq("quiz_id", quizId)
      .order("created_at", { ascending: false })
      .limit(10000),
  ]);
  if (memberRows.error || guestRows.error) throw new Error("takers_load_failed");
  type TakerRow = {
    taker_name: string;
    best_score: number;
    total_questions: number;
    attempts_count: number;
    last_attempt_at: string;
  };
  const byTaker = new Map<string, TakerRow>();
  const fold = (id: unknown, name: unknown, row: Record<string, unknown>) => {
    const key = `${boundedString(id, MAX_UID_LENGTH)}\u0000${boundedString(name, MAX_NAME_LENGTH)}`;
    const score = Number(row.score) || 0;
    const createdAt = boundedString(row.created_at, 64);
    const existing = byTaker.get(key);
    if (!existing) {
      byTaker.set(key, {
        taker_name: boundedString(name, MAX_NAME_LENGTH) || "عضو بدون اسم",
        best_score: score,
        total_questions: Number(row.total_questions) || 0,
        attempts_count: 1,
        last_attempt_at: createdAt,
      });
      return;
    }
    existing.attempts_count += 1;
    if (score > existing.best_score) existing.best_score = score;
    existing.total_questions = Math.max(
      existing.total_questions,
      Number(row.total_questions) || 0,
    );
    if (createdAt > existing.last_attempt_at) {
      existing.last_attempt_at = createdAt;
    }
  };
  for (const row of (memberRows.data ?? []) as Record<string, unknown>[]) {
    fold(row.taker_id, row.taker_name, row);
  }
  for (const row of (guestRows.data ?? []) as Record<string, unknown>[]) {
    fold(row.guest_id, row.guest_name, row);
  }
  return [...byTaker.values()]
    .sort((a, b) => b.last_attempt_at.localeCompare(a.last_attempt_at))
    .slice(0, 500);
}

/**
 * The star bank, read for the signed-in app user. The app cannot read
 * user_reward_balances itself: its Supabase client carries a Firebase token,
 * and the balance is keyed by the app user id this function resolves.
 */
/**
 * Stars for a finished arcade game, credited to the signed-in app user. The
 * caps live in the database, not here: three stars a level, nine a day per
 * game, and the same event keys the web writes, so the two cannot farm each
 * other. The secret word keeps its own function and ledger type, as on the web.
 */
/**
 * Plays today per game, as the database counts them. Level games come back
 * unlimited with canPlay always true; only spin_wheel still counts down.
 */
async function loadMiniGameAllowances(context: ServiceContext, appUid: string): Promise<Record<string, unknown>> {
  const result = await context.client.rpc("mobile_mini_game_allowances", { p_user: appUid });
  if (result.error || !result.data) throw new Error("mini_game_allowance_failed");
  return result.data as Record<string, unknown>;
}

/**
 * Opens a server play session for a run that is starting. The claim pays
 * only against this session, with the score capped by server-measured
 * duration; a claim with no session is refused (no_session).
 */
async function startMiniGameSession(context: ServiceContext, appUid: string, body: Record<string, unknown>): Promise<Record<string, unknown>> {
  const game = boundedString(body.game, 40);
  if (!game || !MINI_GAMES.includes(game)) throw new Error("invalid_game");
  const result = await context.client.rpc("mobile_start_mini_game_session", {
    p_user: appUid,
    p_game: game,
  });
  if (result.error || !result.data) throw new Error("mini_game_session_failed");
  const row = result.data as Record<string, unknown>;
  return {
    ok: row.ok === true,
    reason: typeof row.reason === "string" ? row.reason : null,
    session_id: typeof row.session_id === "string" ? row.session_id : null,
    game: typeof row.game === "string" ? row.game : game,
    started_at: typeof row.started_at === "string" ? row.started_at : null,
    expires_at: typeof row.expires_at === "string" ? row.expires_at : null,
  };
}

/**
 * Records a finished run and returns what the database paid for it. The app
 * sends the score and the run's server session: the day, the reward and
 * the payout are the row's, exactly as on the web. Level games have no
 * daily limit to hit.
 */
async function claimMiniGamePlay(context: ServiceContext, appUid: string, body: Record<string, unknown>): Promise<Record<string, unknown>> {
  const game = boundedString(body.game, 40);
  if (!game || !MINI_GAMES.includes(game)) throw new Error("invalid_game");

  // A game's own score, not a quiz result: the board is played on the device and
  // the database turns the score into coins and XP. Quiz answers are graded
  // server-side and never send a score from here.
  const rawScore = body.score;
  const gameScore = typeof rawScore === "number" && Number.isFinite(rawScore)
    ? Math.trunc(rawScore)
    : typeof rawScore === "string" && /^[0-9]{1,7}$/.test(rawScore) ? Number(rawScore) : Number.NaN;
  if (!Number.isInteger(gameScore) || gameScore < 0 || gameScore > MAX_GAME_SCORE) throw new Error("invalid_score");

  // The run's idempotency key, minted on the phone before the first
  // send: a background-sync replay after a lost response presents the
  // same key and the database answers with the original outcome
  // instead of paying the run twice.
  const rawKey = typeof body.client_event_key === "string" ? body.client_event_key.trim() : "";
  const clientEventKey = /^[A-Za-z0-9_-]{1,120}$/.test(rawKey) ? rawKey : null;
  const rawSession = typeof body.session_id === "string" ? body.session_id.trim() : "";
  const sessionId = /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/.test(rawSession)
    ? rawSession
    : null;
  const result = await context.client.rpc("mobile_claim_mini_game_play", {
    p_user: appUid,
    p_game: game,
    p_score: gameScore,
    p_client_event_key: clientEventKey,
    p_session_id: sessionId,
  });
  if (result.error) {
    const message = `${result.error.message || ""}`;
    if (message.includes("unknown_game")) {
      // A known game the database has not learned yet (migration not applied).
      // Fail soft with the same refusal shape the web claim returns, so the app
      // shows its "reward being prepared" note instead of an error; the run's
      // stars land through their own path either way.
      return {
        ok: false,
        reason: "unknown_game",
        score: 0,
        coins_awarded: 0,
        xp_awarded: 0,
        coins: 0,
        points: 0,
        level: 1,
        xp: 0,
        allowance: null,
      };
    }
    throw new Error("mini_game_play_failed");
  }
  const row = (result.data ?? {}) as Record<string, unknown>;
  return {
    ok: row.ok === true,
    reason: typeof row.reason === "string" ? row.reason : null,
    score: Number(row.score || 0),
    coins_awarded: Number(row.coins_awarded || 0),
    xp_awarded: Number(row.xp_awarded || 0),
    coins: Number(row.coins || 0),
    points: Number(row.points || 0),
    level: Number(row.level || 1),
    xp: Number(row.xp || 0),
    allowance: row.allowance ?? null,
  };
}

/**
 * Where the player left off in one game: highest cleared level and the stars
 * those levels paid, read from the same ledger rows the web reads through
 * my_game_progress. Any game id the stars path accepts works here.
 */
async function loadGameProgress(context: ServiceContext, appUid: string, body: Record<string, unknown>): Promise<Record<string, unknown>> {
  const game = boundedString(body.game, 40);
  if (!game) throw new Error("invalid_game");

  const result = await context.client.rpc("mobile_my_game_progress", { p_user: appUid, p_game: game });
  if (result.error) {
    const message = `${result.error.message || ""}`;
    if (message.includes("invalid_game")) throw new Error("invalid_game");
    throw new Error("game_progress_failed");
  }
  const row = (result.data ?? {}) as Record<string, unknown>;
  return {
    game: typeof row.game === "string" ? row.game : game,
    cleared_levels: Number(row.cleared_levels || 0),
    stars: Number(row.stars || 0),
    total_stars: Number(row.total_stars || 0),
  };
}

async function awardGameStars(context: ServiceContext, appUid: string, body: Record<string, unknown>): Promise<Record<string, unknown>> {
  const game = boundedString(body.game, 40);
  if (!game) throw new Error("invalid_game");

  const rawLevel = body.level;
  const level = typeof rawLevel === "number" && Number.isInteger(rawLevel) ? rawLevel : typeof rawLevel === "string" && /^[0-9]{1,4}$/.test(rawLevel) ? Number(rawLevel) : Number.NaN;
  if (!Number.isInteger(level) || level < 1 || level > MAX_GAME_LEVEL) throw new Error("invalid_level");

  const rawStars = body.stars;
  const stars = typeof rawStars === "number" && Number.isInteger(rawStars) ? rawStars : typeof rawStars === "string" && /^[0-9]{1,2}$/.test(rawStars) ? Number(rawStars) : Number.NaN;
  if (!Number.isInteger(stars) || stars < 0 || stars > MAX_GAME_STARS) throw new Error("invalid_star_amount");

  // The award's idempotency key, minted on the phone before the first
  // send: a background-sync replay after a lost response presents the
  // same key and the database answers with the original award instead
  // of paying the completion's stars twice.
  const rawKey = typeof body.client_event_key === "string" ? body.client_event_key.trim() : "";
  const clientEventKey = /^[A-Za-z0-9_-]{1,120}$/.test(rawKey) ? rawKey : null;
  const isSecretWord = game === "secret_word";
  let result = isSecretWord
    ? await context.client.rpc("mobile_award_secret_word_stars", { p_user: appUid, p_level: level, p_stars: stars, p_client_event_key: clientEventKey })
    : await context.client.rpc("mobile_award_game_stars", { p_user: appUid, p_game: game, p_level: level, p_stars: stars, p_client_event_key: clientEventKey });
  if (result.error && /p_client_event_key|client_event_key/.test(`${result.error.message || ""}`)) {
    // Idempotency migration not applied yet: the old award still pays.
    result = isSecretWord
      ? await context.client.rpc("mobile_award_secret_word_stars", { p_user: appUid, p_level: level, p_stars: stars })
      : await context.client.rpc("mobile_award_game_stars", { p_user: appUid, p_game: game, p_level: level, p_stars: stars });
  }
  if (result.error) {
    const message = `${result.error.message || ""}`;
    if (message.includes("invalid_game")) throw new Error("invalid_game");
    if (message.includes("invalid_level")) throw new Error("invalid_level");
    if (message.includes("invalid_star_amount")) throw new Error("invalid_star_amount");
    throw new Error("reward_award_failed");
  }
  const row = (result.data ?? {}) as Record<string, unknown>;
  return {
    stars_awarded: Number(row.stars_awarded || 0),
    total_stars: Number(row.total_stars || 0),
    duplicate: row.duplicate === true,
    reason: typeof row.reason === "string" ? row.reason : null,
  };
}

/**
 * The daily wheel. The server rolls the prize and grants it; the app only learns
 * which slice won, so the wheel can never pay something the server did not.
 */
async function claimLuckyWheel(context: ServiceContext, appUid: string): Promise<Record<string, unknown>> {
  const result = await context.client.rpc("mobile_claim_lucky_wheel", { p_user: appUid });
  if (result.error) {
    const message = `${result.error.message || ""}`;
    if (message.includes("already_claimed_today") || message.includes("already_claimed_ever")) return { claimed: false, already_claimed: true, claimed_ever: true, once_only: true };
    if (message.includes("Authentication required")) throw new Error("invalid_user");
    throw new Error("lucky_wheel_failed");
  }
  const row = (result.data ?? {}) as Record<string, unknown>;
  const prize = (row.prize ?? {}) as Record<string, unknown>;
  return {
    claimed: row.claimed === true,
    already_claimed: false,
    segment_index: Number(row.segment_index ?? 0),
    prize_label: typeof prize.label === "string" ? prize.label : null,
    prize_type: typeof prize.type === "string" ? prize.type : null,
    prize_amount: Number(prize.amount ?? 0),
    coins_awarded: Number(row.coins_awarded ?? 0),
    points_awarded: Number(row.points_awarded ?? 0),
    coins: Number(row.coins ?? 0),
    points: Number(row.points ?? 0),
    stars_awarded: Number(row.stars_awarded ?? 0),
    claim_date: typeof row.claim_date === "string" ? row.claim_date : null,
  };
}

/** The daily mystery box, claimed for the signed-in app user. */
async function claimDailyGift(context: ServiceContext, appUid: string): Promise<Record<string, unknown>> {
  const result = await context.client.rpc("mobile_claim_daily_gift", { p_user: appUid });
  if (result.error) {
    const message = `${result.error.message || ""}`;
    if (message.includes("invalid_user")) throw new Error("invalid_user");
    throw new Error("daily_gift_failed");
  }
  const row = (result.data ?? {}) as Record<string, unknown>;
  return {
    claimed: row.claimed === true,
    claimed_ever: row.claimed_ever === true,
    once_only: true,
    day_number: Number(row.day_number || 0),
    streak: Number(row.streak || 0),
    points: Number(row.points || 0),
    coins: Number(row.coins || 0),
    claim_date: typeof row.claim_date === "string" ? row.claim_date : null,
  };
}

async function loadRewardBalance(context: ServiceContext, appUid: string): Promise<Record<string, number>> {
  const result = await context.client.rpc("mobile_reward_balance", { p_user: appUid });
  if (result.error || !result.data) throw new Error("reward_balance_failed");
  const row = result.data as Record<string, unknown>;
  return {
    stars: Number(row.stars || 0),
    coins: Number(row.coins || 0),
    // Points only when the database function sends them; before the
    // combined migration lands the store honestly shows «—», not zero.
    ...(row.points === undefined || row.points === null
      ? {}
      : { points: Number(row.points || 0) }),
  };
}

/** Spends stars on coins at the store's fixed rate, for the signed-in app user. */
async function exchangeStarsForCoins(context: ServiceContext, appUid: string, body: Record<string, unknown>): Promise<Record<string, number>> {
  const raw = body.stars;
  const stars = typeof raw === "number" && Number.isInteger(raw) ? raw : typeof raw === "string" && /^[0-9]{1,6}$/.test(raw) ? Number(raw) : Number.NaN;
  if (!Number.isInteger(stars) || stars < 1 || stars > MAX_STARS_EXCHANGE) throw new Error("invalid_star_amount");

  const result = await context.client.rpc("mobile_exchange_stars_for_coins", { p_user: appUid, p_stars: stars });
  if (result.error) {
    const message = `${result.error.message || ""}`;
    if (message.includes("not_enough_stars")) throw new Error("not_enough_stars");
    if (message.includes("invalid_star_amount")) throw new Error("invalid_star_amount");
    throw new Error("reward_exchange_failed");
  }
  const row = (result.data ?? {}) as Record<string, unknown>;
  return {
    coins_awarded: Number(row.coins_awarded || 0),
    total_coins: Number(row.total_coins || 0),
    stars_left: Number(row.stars_left || 0),
  };
}

/// ---------------------------------------------------------------------------
/// Parity Pack 2 — offers, public profile + follow, rewards depth, daily quiz.
///
/// Every action below is scoped by the uid resolved from the Firebase token;
/// a uid in the request body is only ever a *target* (whose profile, whom to
/// follow), never the actor. Errors are typed codes the app maps to Arabic:
/// not_available (the retention migration is not applied yet), validation,
/// not_found, forbidden, conflict, rate_limited. Reads fail soft per section
/// where the web does; writes never fake success.
/// ---------------------------------------------------------------------------

const PARITY_ERROR_STATUS: Record<string, number> = {
  not_available: 503,
  validation: 400,
  not_found: 404,
  forbidden: 403,
  conflict: 409,
  rate_limited: 429,
  plan_unavailable: 409,
  coupon_not_found: 404,
  coupon_inactive: 409,
  coupon_expired: 409,
  coupon_used_up: 409,
  coupon_not_for_plan: 409,
  coupon_already_used: 409,
  too_many_pending: 409,
  plan_required: 403,
  trial_unavailable: 409,
  payment_unavailable: 503,
  receipt_required: 400,
  receipt_too_large: 413,
  classroom_not_found: 404,
  classroom_forbidden: 403,
  classroom_code_invalid: 404,
  classroom_limit: 409,
  classroom_messages_closed: 403,
  classroom_media_closed: 403,
  already_claimed: 409,
  challenge_incomplete: 409,
  season_inactive: 409,
  season_requirement: 409,
  blocked: 403,
  suspended: 403,
  edit_window_expired: 409,
  already_reported: 409,
  already_reviewed: 409,
  trial_cannot_replace_paid: 409,
  trial_already_used: 409,
  conversation_not_found: 404,
  mock_pool_empty: 409,
  mock_already_scored: 409,
  mock_expired: 410,
  duel_not_found: 404,
  duel_unavailable: 409,
  duel_limit: 429,
  duel_self_join: 409,
  duel_not_participant: 403,
  duel_not_active: 409,
  duel_sequence: 409,
  teacher_forbidden: 403,
  handle_taken: 409,
  handle_invalid: 400,
  referral_self: 409,
  referral_already: 409,
  referral_cap: 409,
  referral_not_found: 404,
  season_full: 409,
  study_subject_limit: 409,
  study_material_limit: 409,
  study_explanation_limit: 409,
  study_subject_over_plan: 409,
};

function parityFailure(code: string): Response {
  return response({ error: code }, PARITY_ERROR_STATUS[code] ?? 500);
}

/// In-isolate fallback buckets, used only until the rate-limit migration
/// lands (the Postgres counter is the real one; isolates do not share
/// memory, so this is a floor, not the ceiling).
const parityRateBuckets = new Map<string, { window: number; count: number }>();

async function parityRateLimit(
  context: ServiceContext,
  appUid: string,
  action: string,
  limit: number,
  windowSeconds: number,
): Promise<void> {
  const result = await context.client.rpc("mobile_rate_limit_hit", {
    p_user: appUid,
    p_action: action,
    p_limit: limit,
    p_window_seconds: windowSeconds,
  });
  if (!result.error) {
    if (result.data === false) throw new Error("rate_limited");
    return;
  }
  const window = Math.floor(Date.now() / 1000 / windowSeconds);
  const key = `${appUid}|${action}`;
  const bucket = parityRateBuckets.get(key);
  const count = bucket && bucket.window === window ? bucket.count + 1 : 1;
  parityRateBuckets.set(key, { window, count });
  if (parityRateBuckets.size > 5000) parityRateBuckets.clear();
  if (count > limit) throw new Error("rate_limited");
}

/// True when PostgREST says the function is not in the schema cache — the
/// retention migration has not been applied to this database yet.
function rpcMissing(error: { message?: string; code?: string } | null): boolean {
  if (!error) return false;
  const message = error.message ?? "";
  return error.code === "PGRST202" || message.includes("Could not find the function");
}

/// Calls one of the retention migration's *_for functions. A missing
/// function is not_available (the app hides the section); any other error
/// keeps its message so the caller can map the database's own refusals
/// ("Challenge is not complete yet", "Task not found", …).
async function rpcFor(
  context: ServiceContext,
  name: string,
  args: Record<string, unknown>,
): Promise<unknown> {
  const result = await context.client.rpc(name, args);
  if (result.error) {
    if (rpcMissing(result.error)) throw new Error("not_available");
    throw new Error(`rpc_refused:${result.error.message ?? "unknown"}`);
  }
  return result.data;
}

function rpcRefusal(error: unknown): string {
  const message = error instanceof Error ? error.message : "";
  return message.startsWith("rpc_refused:") ? message.slice("rpc_refused:".length) : message;
}

function asRows(data: unknown): Record<string, unknown>[] {
  if (Array.isArray(data)) {
    return data.filter((row) => row && typeof row === "object") as Record<string, unknown>[];
  }
  if (data && typeof data === "object") return [data as Record<string, unknown>];
  return [];
}

function asObject(data: unknown): Record<string, unknown> {
  const rows = asRows(data);
  return rows[0] ?? {};
}

/// The member's Cairo calendar date, as the daily gift/box store it.
function cairoDateKey(now = new Date()): string {
  return new Intl.DateTimeFormat("en-CA", {
    timeZone: "Africa/Cairo",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).format(now);
}

// --- Offers -----------------------------------------------------------------
// get_published_offers / get_offer_by_slug are anon-callable SECURITY DEFINER
// reads (20261130160000); the list never carries the coupon code, the slug
// read does. The code comes from the database or not at all.

const OFFER_SLUG_PATTERN = /^[a-z0-9][a-z0-9-]{2,59}$/;

async function loadOffers(context: ServiceContext, appUid: string): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "offers_list", 120, 60);
  const result = await context.client.rpc("get_published_offers");
  if (result.error) throw new Error("not_available");
  return { offers: asRows(result.data).slice(0, 50) };
}

async function loadOfferDetail(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const slug = boundedString(body.slug, 60).toLowerCase();
  if (!OFFER_SLUG_PATTERN.test(slug)) throw new Error("validation");
  await parityRateLimit(context, appUid, "offer_detail", 120, 60);
  const result = await context.client.rpc("get_offer_by_slug", { p_slug: slug });
  if (result.error) throw new Error("not_available");
  const offer = asRows(result.data)[0];
  if (!offer) throw new Error("not_found");
  return { offer };
}

// --- Public profile + follow ------------------------------------------------
// get_public_profile resolves uid OR custom_id and is anon-callable; the
// rest is composed here from the same tables the web reads. The social
// visibility toggle is encoded in users.location as a `social:hidden`
// chunk among `||`-separated markers (src/lib/profileLocation.ts) — read
// it exactly as the web does, and never show the raw markers as a place.

function parseProfileLocation(raw: unknown): { display: string; socialVisible: boolean } {
  const chunks = String(raw ?? "").split("||").map((chunk) => chunk.trim());
  const social = chunks.find((chunk) => chunk.toLowerCase().startsWith("social:"))
    ?.slice("social:".length).trim().toLowerCase();
  const hiddenMarkers = ["lanyard:", "social:", "bg:", "custombg:", "covertext:", "cover:", "github:", "country:"];
  const display = chunks
    .filter((chunk) => chunk && !hiddenMarkers.some((marker) => chunk.toLowerCase().startsWith(marker)))
    .join(", ");
  return {
    display,
    socialVisible: social !== "hidden" && social !== "off" && social !== "private",
  };
}

async function resolvePublicProfile(
  context: ServiceContext,
  target: string,
): Promise<Record<string, unknown>> {
  const result = await context.client.rpc("get_public_profile", { p_user_id: target });
  if (result.error) throw new Error("not_available");
  const profile = asRows(result.data)[0];
  if (!profile || !boundedString(profile.uid, MAX_UID_LENGTH)) throw new Error("not_found");
  return profile;
}

async function followCounts(
  context: ServiceContext,
  uid: string,
): Promise<{ followers: number; following: number }> {
  const [followers, following] = await Promise.all([
    context.client.from("follows").select("id", { count: "exact", head: true }).eq("following_id", uid),
    context.client.from("follows").select("id", { count: "exact", head: true }).eq("follower_id", uid),
  ]);
  return { followers: followers.count ?? 0, following: following.count ?? 0 };
}

async function loadPublicProfile(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const target = boundedString(body.user_id, MAX_UID_LENGTH);
  if (!target) throw new Error("validation");
  await parityRateLimit(context, appUid, "public_profile", 120, 60);
  const row = await resolvePublicProfile(context, target);
  const uid = boundedString(row.uid, MAX_UID_LENGTH);
  const isSelf = uid === appUid;
  const location = parseProfileLocation(row.location);
  const socialVisible = location.socialVisible || isSelf;

  const [quizzesResult, quizCountResult, completionsResult, completionCountResult, balanceResult, earnedResult, counts, followingResult] =
    await Promise.all([
      context.client
        .from("quizzes")
        .select("id, title, description, category, creator_id, creator_name, total_plays, avg_rating, created_at")
        .eq("creator_id", uid)
        .eq("distribution_routing", "public")
        .eq("visibility", "public")
        .order("created_at", { ascending: false })
        .limit(12),
      context.client
        .from("quizzes")
        .select("id", { count: "exact", head: true })
        .eq("creator_id", uid)
        .eq("distribution_routing", "public")
        .eq("visibility", "public"),
      context.client
        .from("completions")
        .select("score, total_questions")
        .eq("taker_id", uid)
        .order("created_at", { ascending: false })
        .limit(500),
      context.client
        .from("completions")
        .select("id", { count: "exact", head: true })
        .eq("taker_id", uid),
      context.client
        .from("user_reward_balances")
        .select("points, coins, level, daily_streak, vip_tier")
        .eq("user_id", uid)
        .maybeSingle(),
      context.client
        .from("user_reward_badges")
        .select("badge_id, earned_at")
        .eq("user_id", uid)
        .order("earned_at", { ascending: false })
        .limit(24),
      socialVisible ? followCounts(context, uid) : Promise.resolve(null),
      isSelf
        ? Promise.resolve({ data: null, error: null })
        : context.client.from("follows").select("id").eq("follower_id", appUid).eq("following_id", uid).maybeSingle(),
    ]);

  // Accuracy over the newest completions, the same average the own-profile
  // model computes. A failed read omits the stat instead of printing 0.
  let accuracy: number | null = null;
  let completionsCount: number | null = null;
  if (!completionsResult.error && Array.isArray(completionsResult.data)) {
    const valid = (completionsResult.data as Record<string, unknown>[])
      .filter((item) => Number(item.total_questions) > 0);
    // Exact total from the count query; the 500-row sample only feeds
    // the accuracy average, so a busy member's count never caps at 500.
    completionsCount = completionCountResult.error
      ? completionsResult.data.length
      : (completionCountResult.count ?? completionsResult.data.length);
    if (valid.length > 0) {
      const ratio = valid.reduce(
        (sum, item) => sum + Number(item.score) / Number(item.total_questions), 0) / valid.length;
      accuracy = Math.max(0, Math.min(100, Math.round(ratio * 100)));
    }
  }

  // Earned badges with their catalogue names; either read failing hides
  // the rail, never the profile.
  let badges: Record<string, unknown>[] = [];
  if (!earnedResult.error && Array.isArray(earnedResult.data) && earnedResult.data.length > 0) {
    const earned = earnedResult.data as Record<string, unknown>[];
    const ids = earned.map((item) => boundedString(item.badge_id, 120)).filter(Boolean);
    const catalogue = await context.client
      .from("reward_badges")
      .select("id, name, name_ar, description, description_ar, icon, sort_order")
      .in("id", ids);
    if (!catalogue.error && Array.isArray(catalogue.data)) {
      const byId = new Map((catalogue.data as Record<string, unknown>[])
        .map((badge) => [boundedString(badge.id, 120), badge]));
      badges = [];
      for (const item of earned) {
        const badge = byId.get(boundedString(item.badge_id, 120));
        if (badge) badges.push({ ...badge, earned_at: item.earned_at ?? null });
      }
    }
  }

  const balance = !balanceResult.error && balanceResult.data
    ? balanceResult.data as Record<string, unknown>
    : null;

  return {
    profile: {
      uid,
      name: row.name ?? "",
      photo_url: row.photo_url ?? "",
      bio: row.bio ?? "",
      location: location.display,
      custom_id: row.custom_id ?? "",
      badge_tier: row.badge_tier ?? null,
      badge_symbol: row.badge_symbol ?? null,
      badge_color: row.badge_color ?? null,
      name_color: row.name_color ?? null,
      cover_url: row.cover_url ?? "",
      is_premium: row.is_premium === true,
      active_frame_id: row.active_frame_id ?? "",
      active_quiz_frame_id: row.active_quiz_frame_id ?? "",
      xp: Number(row.xp ?? 0),
      created_at: row.created_at ?? null,
      plan_name: row.plan_name ?? null,
    },
    is_self: isSelf,
    is_following: !isSelf && !followingResult.error && followingResult.data != null,
    social_visible: socialVisible,
    followers_count: counts ? counts.followers : null,
    following_count: counts ? counts.following : null,
    stats: {
      quizzes: quizCountResult.error ? null : (quizCountResult.count ?? 0),
      completions: completionsCount,
      accuracy,
      points: balance ? Number(balance.points ?? 0) : null,
      coins: balance ? Number(balance.coins ?? 0) : null,
      level: balance ? Number(balance.level ?? 1) : null,
      daily_streak: balance ? Number(balance.daily_streak ?? 0) : null,
      vip_tier: balance ? boundedString(balance.vip_tier, 40) || "none" : null,
    },
    badges,
    recent_quizzes: quizzesResult.error ? [] : (quizzesResult.data ?? []),
  };
}

async function toggleFollow(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const target = boundedString(body.user_id, MAX_UID_LENGTH);
  if (!target) throw new Error("validation");
  await parityRateLimit(context, appUid, "follow_toggle", 60, 3600);
  const profile = await resolvePublicProfile(context, target);
  const uid = boundedString(profile.uid, MAX_UID_LENGTH);
  if (uid === appUid) throw new Error("validation");

  const existing = await context.client
    .from("follows").select("id")
    .eq("follower_id", appUid).eq("following_id", uid).maybeSingle();
  if (existing.error) throw new Error("conflict");

  let isFollowing: boolean;
  if (existing.data) {
    const removed = await context.client
      .from("follows").delete()
      .eq("follower_id", appUid).eq("following_id", uid);
    if (removed.error) throw new Error("conflict");
    isFollowing = false;
  } else {
    // The web's id shape (db.ts toggleFollowUser); the unique pair makes a
    // raced double-tap a success, not an error.
    const id = `flw_${appUid.slice(0, 10)}_${uid.slice(0, 10)}_${Date.now()}`;
    const inserted = await context.client
      .from("follows").insert({ id, follower_id: appUid, following_id: uid });
    if (inserted.error && inserted.error.code !== "23505") throw new Error("conflict");
    isFollowing = true;
  }
  const counts = await followCounts(context, uid);
  return { is_following: isFollowing, followers_count: counts.followers, user_id: uid };
}

async function loadFollowList(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
  kind: "followers" | "following",
): Promise<Record<string, unknown>> {
  const target = boundedString(body.user_id, MAX_UID_LENGTH);
  if (!target) throw new Error("validation");
  const requested = Number(body.limit);
  const limit = Number.isInteger(requested) ? Math.min(Math.max(requested, 1), 60) : 60;
  await parityRateLimit(context, appUid, `${kind}_list`, 120, 60);
  const profile = await resolvePublicProfile(context, target);
  const uid = boundedString(profile.uid, MAX_UID_LENGTH);
  if (uid !== appUid && !parseProfileLocation(profile.location).socialVisible) {
    throw new Error("forbidden");
  }
  const column = kind === "followers" ? "follower_id" : "following_id";
  const matchColumn = kind === "followers" ? "following_id" : "follower_id";
  const rows = await context.client
    .from("follows").select(column).eq(matchColumn, uid).limit(limit);
  if (rows.error) throw new Error("conflict");
  const ids = ((rows.data ?? []) as Record<string, unknown>[])
    .map((row) => boundedString(row[column], MAX_UID_LENGTH)).filter(Boolean);
  if (ids.length === 0) return { users: [] };

  const [usersResult, mineResult] = await Promise.all([
    context.client
      .from("users")
      .select("uid, name, photo_url, custom_id, active_frame_id")
      .in("uid", ids),
    context.client
      .from("follows").select("following_id")
      .eq("follower_id", appUid).in("following_id", ids),
  ]);
  if (usersResult.error) throw new Error("conflict");
  const byId = new Map(((usersResult.data ?? []) as Record<string, unknown>[])
    .map((user) => [boundedString(user.uid, MAX_UID_LENGTH), user]));
  const mine = new Set(((mineResult.data ?? []) as Record<string, unknown>[])
    .map((row) => boundedString(row.following_id, MAX_UID_LENGTH)));
  return {
    users: ids
      .map((id) => byId.get(id))
      .filter((user): user is Record<string, unknown> => user !== undefined)
      .map((user) => ({
        uid: user.uid,
        name: user.name ?? "",
        photo_url: user.photo_url ?? "",
        custom_id: user.custom_id ?? "",
        active_frame_id: user.active_frame_id ?? "",
        is_self: user.uid === appUid,
        is_following: mine.has(boundedString(user.uid, MAX_UID_LENGTH)),
      })),
  };
}

// --- Rewards depth ------------------------------------------------------------
// The summary is the web's eight reads (db.ts getRewardsSummary) done here
// on the resolved uid, plus today's challenge progress counted the way
// claim_daily_challenge counts it — the web list never fills progress in,
// so its bars sit at zero; the app shows the real count. Each section
// fails soft on its own: a missing table hides its card, not the screen.

async function loadRewardsSummary(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "rewards_summary", 120, 60);
  const todayUtc = new Date().toISOString().slice(0, 10);
  const cairoToday = cairoDateKey();
  const [balanceRes, levelsRes, badgesRes, earnedRes, ledgerRes, vipRes, challengeRes, giftRes, todayRes, createdRes, claimedRes] =
    await Promise.all([
      context.client.from("user_reward_balances")
        .select("points, coins, level, daily_streak, last_daily_claim, vip_tier")
        .eq("user_id", appUid).maybeSingle(),
      context.client.from("reward_levels").select("level, name, name_ar, min_points").order("level"),
      context.client.from("reward_badges")
        .select("id, name, name_ar, description, description_ar, icon, sort_order").order("sort_order"),
      context.client.from("user_reward_badges").select("badge_id, earned_at")
        .eq("user_id", appUid).order("earned_at", { ascending: false }),
      context.client.from("reward_points_ledger")
        .select("id, points, coins, event_type, event_key, reference_id, metadata, created_at")
        .eq("user_id", appUid).order("created_at", { ascending: false }).limit(12),
      context.client.from("vip_tiers")
        .select("id, name, name_ar, min_points, points_multiplier, daily_coin_bonus, challenge_slots, color, sort_order")
        .order("min_points"),
      context.client.from("reward_challenge_templates")
        .select("id, name, name_ar, description, description_ar, event_type, target, points_reward, coins_reward, icon, sort_order, is_active")
        .eq("is_active", true).order("sort_order"),
      context.client.from("daily_gift_claims")
        .select("claim_date, day_number, points_reward, coins_reward")
        .eq("user_id", appUid).eq("claim_date", cairoToday).maybeSingle(),
      context.client.from("completions").select("score, total_questions")
        .eq("taker_id", appUid).gte("created_at", `${todayUtc}T00:00:00Z`).limit(500),
      context.client.from("quizzes").select("id", { count: "exact", head: true })
        .eq("creator_id", appUid).gte("created_at", `${todayUtc}T00:00:00Z`),
      context.client.from("reward_points_ledger").select("reference_id")
        .eq("user_id", appUid).eq("event_type", "daily_challenge")
        .gte("created_at", `${todayUtc}T00:00:00Z`).limit(50),
    ]);

  const rows = (result: { data: unknown; error: unknown }): Record<string, unknown>[] =>
    result.error || !Array.isArray(result.data) ? [] : result.data as Record<string, unknown>[];
  const balance = !balanceRes.error && balanceRes.data
    ? balanceRes.data as Record<string, unknown> : null;
  const points = Number(balance?.points ?? 0);
  const coins = Number(balance?.coins ?? 0);
  const level = Number(balance?.level ?? 1);
  const levels = rows(levelsRes);
  const vipTiers = rows(vipRes);
  const currentVip = vipTiers.find((tier) => tier.id === (balance?.vip_tier ?? "none"))
    ?? [...vipTiers].reverse().find((tier) => Number(tier.min_points) <= points)
    ?? null;
  const earnedMap = new Map(rows(earnedRes)
    .map((item) => [boundedString(item.badge_id, 120), item.earned_at ?? null]));
  const recentEntries = rows(ledgerRes);
  const claimedKeys = new Set(rows(claimedRes)
    .map((item) => boundedString(item.reference_id, 120)).filter(Boolean));

  const todayCompletions = rows(todayRes);
  const progressByEvent: Record<string, number> = {
    complete_quiz: todayCompletions.length,
    score_80: todayCompletions.filter((item) =>
      Number(item.total_questions) > 0 &&
      Number(item.score) / Number(item.total_questions) >= 0.8).length,
    perfect_score: todayCompletions.filter((item) =>
      Number(item.total_questions) > 0 &&
      Number(item.score) >= Number(item.total_questions)).length,
    create_quiz: createdRes.error ? 0 : (createdRes.count ?? 0),
  };
  const slots = Math.max(1, Number(currentVip?.challenge_slots ?? 3) || 3);
  const dailyChallenges = rows(challengeRes).slice(0, slots).map((challenge) => ({
    ...challenge,
    progress: progressByEvent[boundedString(challenge.event_type, 60)] ?? 0,
    claimed: claimedKeys.has(boundedString(challenge.id, 120)),
  }));

  // Claimed-today is deliberately redundant on the web (claim row OR
  // last_daily_claim OR ledger); keep all three signals.
  const gift = !giftRes.error && giftRes.data ? giftRes.data as Record<string, unknown> : null;
  const lastDailyClaim = String(balance?.last_daily_claim ?? "").slice(0, 10);
  const giftLedgerToday = recentEntries.find((entry) => {
    if (entry.event_type !== "daily_gift") return false;
    const stamp = String(entry.created_at ?? "").slice(0, 10);
    return stamp === cairoToday || stamp === todayUtc;
  });
  const giftClaimed = Boolean(gift) || lastDailyClaim === cairoToday || Boolean(giftLedgerToday);

  return {
    summary: {
      points,
      coins,
      level,
      daily_streak: Number(balance?.daily_streak ?? 0),
      vip_tier: currentVip ? boundedString(currentVip.id, 40) : "none",
      current_level: levels.find((item) => Number(item.level) === level) ?? null,
      next_level: levels.find((item) => Number(item.min_points) > points) ?? null,
      current_vip: currentVip,
      next_vip: vipTiers.find((tier) => Number(tier.min_points) > points) ?? null,
      badges: rows(badgesRes).map((badge) => ({
        ...badge,
        earned_at: earnedMap.get(boundedString(badge.id, 120)) ?? null,
      })),
      recent_entries: recentEntries,
      daily_challenges: dailyChallenges,
      daily_gift: {
        claimed: giftClaimed,
        claim_date: gift?.claim_date ?? (giftClaimed ? cairoToday : null),
        day_number: gift?.day_number ?? null,
        streak: Number(balance?.daily_streak ?? 0),
        points: gift?.points_reward ?? giftLedgerToday?.points ?? null,
        coins: gift?.coins_reward ?? giftLedgerToday?.coins ?? null,
      },
    },
  };
}

async function loadRewardLedger(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const rawOffset = Number(body.offset);
  const rawLimit = Number(body.limit);
  const offset = Number.isInteger(rawOffset) && rawOffset >= 0 ? Math.min(rawOffset, 100_000) : 0;
  const limit = Number.isInteger(rawLimit) ? Math.min(Math.max(rawLimit, 1), 50) : 20;
  await parityRateLimit(context, appUid, "reward_ledger", 120, 60);
  const result = await context.client
    .from("reward_points_ledger")
    .select("id, points, coins, event_type, event_key, reference_id, metadata, created_at")
    .eq("user_id", appUid)
    .order("created_at", { ascending: false })
    .range(offset, offset + limit);
  if (result.error) throw new Error("conflict");
  const entries = (result.data ?? []) as Record<string, unknown>[];
  return {
    entries: entries.slice(0, limit),
    has_more: entries.length > limit,
    offset,
  };
}

async function claimDailyChallenge(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const challengeId = boundedString(body.challenge_id, 100);
  if (!challengeId) throw new Error("validation");
  await parityRateLimit(context, appUid, "daily_challenges_claim", 30, 3600);
  try {
    const claim = asObject(await rpcFor(context, "claim_daily_challenge_for", {
      p_actor_uid: appUid,
      p_challenge_id: challengeId,
    }));
    return {
      claim: {
        claimed: claim.claimed === true,
        reason: claim.claimed === true ? null : "already_claimed",
        points: Number(claim.points ?? 0),
        coins: Number(claim.coins ?? 0),
        total_points: Number(claim.total_points ?? 0),
      },
    };
  } catch (error) {
    const refusal = rpcRefusal(error);
    if (refusal.includes("Challenge not found")) throw new Error("not_found");
    if (refusal.includes("Challenge is not complete yet")) {
      return { claim: { claimed: false, reason: "not_complete", points: 0, coins: 0, total_points: 0 } };
    }
    throw error;
  }
}

async function loadWeeklyTasks(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "weekly_tasks", 120, 60);
  const data = await rpcFor(context, "get_current_weekly_tasks_for", { p_actor_uid: appUid });
  return { tasks: asRows(data).slice(0, 50) };
}

async function claimWeeklyTask(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const taskId = boundedString(body.task_id, 100);
  if (!taskId) throw new Error("validation");
  await parityRateLimit(context, appUid, "weekly_task_claim", 30, 3600);
  try {
    const claim = asObject(await rpcFor(context, "claim_weekly_task_for", {
      p_actor_uid: appUid,
      p_task_id: taskId,
    }));
    return {
      claim: {
        claimed: claim.claimed === true,
        reason: typeof claim.reason === "string" ? claim.reason : null,
        points: Number(claim.points ?? 0),
        coins: Number(claim.coins ?? 0),
        total_points: Number(claim.total_points ?? 0),
        progress: claim.progress === undefined ? null : Number(claim.progress),
        target: claim.target === undefined ? null : Number(claim.target),
      },
    };
  } catch (error) {
    if (rpcRefusal(error).includes("Task not found")) throw new Error("not_found");
    throw error;
  }
}

// --- Study hub («مذاكرتي») ---------------------------------------------------
// The timetable is built by the deterministic planner (web src/lib/studyPlan.ts,
// mirrored in the app); the server only stores it and the done marks. Actor is
// always the verified uid; the *_for twins are service_role-only in the DB.
async function studyTimetable(
  context: ServiceContext,
  appUid: string,
  action: "study_timetable_get" | "study_timetable_save" | "study_timetable_set_done",
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, action, action === "study_timetable_get" ? 120 : 60, 60);
  if (action === "study_timetable_get") {
    const data = asObject(await rpcFor(context, "study_timetable_get_for", { p_actor_uid: appUid }));
    return { timetable: data.timetable ?? null, done: asRows(data.done) };
  }
  if (action === "study_timetable_save") {
    const minutes = Number(body.minutes_per_day);
    const startDate = boundedString(body.start_date, 10);
    const examDate = body.exam_date == null ? null : boundedString(body.exam_date, 10);
    const plan = body.plan;
    if (![30, 60, 90].includes(minutes)
      || !/^\d{4}-\d{2}-\d{2}$/.test(startDate)
      || (examDate !== null && !/^\d{4}-\d{2}-\d{2}$/.test(examDate))
      || !plan || typeof plan !== "object" || Array.isArray(plan)
      || JSON.stringify(plan).length > 131072) {
      throw new Error("validation");
    }
    const saved = asObject(await rpcFor(context, "study_timetable_save_for", {
      p_actor_uid: appUid,
      p_minutes_per_day: minutes,
      p_exam_date: examDate,
      p_start_date: startDate,
      p_plan: plan,
    }));
    return { timetable: saved };
  }
  const itemId = boundedString(body.item_id, 200);
  if (!itemId || typeof body.done !== "boolean") throw new Error("validation");
  const row = asObject(await rpcFor(context, "study_timetable_set_done_for", {
    p_actor_uid: appUid,
    p_item_id: itemId,
    p_done: body.done,
  }));
  return { done_item: row };
}

// --- Study hub v2/v3 («مذاكرتي»): subject → lecture/section materials,
// each with its own explanations + linked quizzes + completion ----------
// Storage + plan caps/retention live in the DB RPCs (20270101160000,
// 20270101180000); this layer only validates shape and passes the verified
// actor uid. AI explanation generation stays on the Cosmo gateway and quiz
// creation on the create path — nothing here generates member content.
const STUDY_HUB_ACTIONS = [
  "study_hub_get",
  "study_subject_upsert",
  "study_subject_delete",
  "study_material_add",
  "study_material_update",
  "study_material_delete",
  "study_material_set_completed",
  "study_material_quiz_link",
  "study_material_quiz_unlink",
  "study_explanation_add",
  "study_explanation_delete",
  "study_month_focus_set",
] as const;
type StudyHubAction = (typeof STUDY_HUB_ACTIONS)[number];

function studyUuid(value: unknown): string | null {
  return typeof value === "string"
    && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value)
    ? value
    : null;
}

function studyText(value: unknown, maxLength: number): string | null {
  // No silent truncation of member text: over-long input is a validation
  // error, matching the RPC checks.
  return typeof value === "string" && value.length <= maxLength ? value : null;
}

async function studyHubInner(
  context: ServiceContext,
  appUid: string,
  action: StudyHubAction,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, action, action === "study_hub_get" ? 120 : 60, 60);
  if (action === "study_hub_get") {
    const month = body.month == null ? null : boundedString(body.month, 7);
    if (month !== null && !/^\d{4}-(0[1-9]|1[0-2])$/.test(month)) {
      throw new Error("validation");
    }
    return asObject(await rpcFor(context, "study_hub_get_for", {
      p_actor_uid: appUid,
      p_month: month,
    }));
  }
  if (action === "study_subject_upsert") {
    const subjectId = body.subject_id == null ? null : studyUuid(body.subject_id);
    const name = studyText(body.name, 120);
    const month = boundedString(body.target_month, 7);
    const examDate = body.exam_date == null ? null : boundedString(body.exam_date, 10);
    if ((body.subject_id != null && subjectId === null) || !name?.trim()
      || !/^\d{4}-(0[1-9]|1[0-2])$/.test(month)
      || (examDate !== null && !/^\d{4}-\d{2}-\d{2}$/.test(examDate))) {
      throw new Error("validation");
    }
    const saved = asObject(await rpcFor(context, "study_subject_upsert_for", {
      p_actor_uid: appUid,
      p_subject_id: subjectId,
      p_name: name,
      p_target_month: month,
      p_exam_date: examDate,
      p_color_key: boundedString(body.color_key, 20) || "turquoise",
      p_icon_key: boundedString(body.icon_key, 20) || "book",
      p_sort_order: Number.isInteger(body.sort_order) ? body.sort_order : 0,
      p_archived: body.archived === true,
    }));
    return { subject: saved };
  }
  if (action === "study_subject_delete" || action === "study_material_delete"
    || action === "study_explanation_delete") {
    const id = studyUuid(body.subject_id ?? body.material_id ?? body.explanation_id);
    if (!id) throw new Error("validation");
    const rpc = action === "study_subject_delete"
      ? ["study_subject_delete_for", "p_subject_id"]
      : action === "study_material_delete"
        ? ["study_material_delete_for", "p_material_id"]
        : ["study_explanation_delete_for", "p_explanation_id"];
    return asObject(await rpcFor(context, rpc[0], {
      p_actor_uid: appUid,
      [rpc[1]]: id,
    }));
  }
  if (action === "study_material_add") {
    const subjectId = studyUuid(body.subject_id);
    const kind = boundedString(body.kind, 10);
    // v3: محاضرة/سكشن. Absent (old clients) defaults to lecture, matching
    // the RPC default; anything else is a validation error, never coerced.
    const materialType = body.material_type == null
      ? "lecture"
      : boundedString(body.material_type, 10);
    const title = studyText(body.title, 200);
    const sourceRef = body.source_ref == null ? null : studyText(body.source_ref, 500);
    const note = body.note == null ? null : studyText(body.note, 2000);
    if (!subjectId || !["file", "quiz", "note", "link"].includes(kind)
      || !["lecture", "section"].includes(materialType)
      || !title?.trim()
      || (body.source_ref != null && sourceRef === null)
      || (body.note != null && note === null)) {
      throw new Error("validation");
    }
    const saved = asObject(await rpcFor(context, "study_material_add_for", {
      p_actor_uid: appUid,
      p_subject_id: subjectId,
      p_kind: kind,
      p_title: title,
      p_source_ref: sourceRef,
      p_note: note,
      p_material_type: materialType,
    }));
    return { material: saved };
  }
  if (action === "study_material_update") {
    const materialId = studyUuid(body.material_id);
    const kind = boundedString(body.kind, 10);
    const materialType = body.material_type == null
      ? "lecture"
      : boundedString(body.material_type, 10);
    const title = studyText(body.title, 200);
    const sourceRef = body.source_ref == null ? null : studyText(body.source_ref, 500);
    const note = body.note == null ? null : studyText(body.note, 2000);
    if (!materialId || !["file", "quiz", "note", "link"].includes(kind)
      || !["lecture", "section"].includes(materialType)
      || !title?.trim()
      || (body.source_ref != null && sourceRef === null)
      || (body.note != null && note === null)) {
      throw new Error("validation");
    }
    const saved = asObject(await rpcFor(context, "study_material_update_for", {
      p_actor_uid: appUid,
      p_material_id: materialId,
      p_kind: kind,
      p_title: title,
      p_source_ref: sourceRef,
      p_note: note,
      p_material_type: materialType,
    }));
    return { material: saved };
  }
  if (action === "study_material_set_completed") {
    const materialId = studyUuid(body.material_id);
    if (!materialId || typeof body.completed !== "boolean") {
      throw new Error("validation");
    }
    const saved = asObject(await rpcFor(context, "study_material_set_completed_for", {
      p_actor_uid: appUid,
      p_material_id: materialId,
      p_completed: body.completed,
    }));
    return { material: saved };
  }
  if (action === "study_material_quiz_link" || action === "study_material_quiz_unlink") {
    const materialId = studyUuid(body.material_id);
    const quizId = studyText(body.quiz_id, 200);
    if (!materialId || !quizId?.trim()) {
      throw new Error("validation");
    }
    return asObject(await rpcFor(
      context,
      action === "study_material_quiz_link"
        ? "study_material_quiz_link_for"
        : "study_material_quiz_unlink_for",
      {
        p_actor_uid: appUid,
        p_material_id: materialId,
        p_quiz_id: quizId.trim(),
      },
    ));
  }
  if (action === "study_explanation_add") {
    const subjectId = studyUuid(body.subject_id);
    const materialId = body.material_id == null ? null : studyUuid(body.material_id);
    const title = studyText(body.title, 200);
    const bodyMd = studyText(body.body_md, 32768);
    const sourceKind = boundedString(body.source_kind, 10) || "cosmo";
    const jobRef = body.cosmo_job_ref == null ? null : studyText(body.cosmo_job_ref, 200);
    if (!subjectId || (body.material_id != null && materialId === null)
      || !title?.trim() || !bodyMd?.trim()
      || !["cosmo", "manual"].includes(sourceKind)
      || (body.cosmo_job_ref != null && jobRef === null)) {
      throw new Error("validation");
    }
    const saved = asObject(await rpcFor(context, "study_explanation_add_for", {
      p_actor_uid: appUid,
      p_subject_id: subjectId,
      p_title: title,
      p_body_md: bodyMd,
      p_source_kind: sourceKind,
      p_cosmo_job_ref: jobRef,
      p_material_id: materialId,
    }));
    return { explanation: saved };
  }
  // study_month_focus_set
  const month = boundedString(body.month, 7);
  const focus = studyText(body.focus ?? "", 500);
  const goal = body.goal_quizzes == null ? null : Number(body.goal_quizzes);
  if (!/^\d{4}-(0[1-9]|1[0-2])$/.test(month) || focus === null
    || (goal !== null && (!Number.isInteger(goal) || goal < 0 || goal > 1000))) {
    throw new Error("validation");
  }
  const saved = asObject(await rpcFor(context, "study_month_focus_set_for", {
    p_actor_uid: appUid,
    p_month: month,
    p_focus: focus,
    p_goal_quizzes: goal,
  }));
  return { month_focus: saved };
}

async function studyHub(
  context: ServiceContext,
  appUid: string,
  action: StudyHubAction,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  try {
    return await studyHubInner(context, appUid, action, body);
  } catch (error) {
    // Surface the DB's typed refusals so the app can show the upgrade
    // message for plan caps instead of a generic conflict.
    const refusal = rpcRefusal(error);
    for (const code of [
      "study_subject_limit", "study_material_limit",
      "study_explanation_limit", "study_subject_over_plan",
      "not_found", "not_authenticated",
    ]) {
      if (refusal.includes(code)) {
        throw new Error(code === "not_authenticated" ? "forbidden" : code);
      }
    }
    if (refusal.startsWith("invalid_")) throw new Error("validation");
    throw error;
  }
}

async function loadVipWeeklyLeaderboard(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "vip_weekly_leaderboard", 120, 60);
  const data = await rpcFor(context, "get_weekly_vip_leaderboard_for", { p_actor_uid: appUid });
  return { entries: asRows(data).slice(0, 51) };
}

async function dailyBox(
  context: ServiceContext,
  appUid: string,
  action: "daily_box_status" | "daily_box_odds" | "daily_box_claim",
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const requestId = boundedString(body.client_request_id, 120);
  if (body.client_request_id !== undefined && requestId.length < 8) {
    throw new Error("validation");
  }
  await parityRateLimit(context, appUid, action, action === "daily_box_claim" ? 30 : 120,
    action === "daily_box_claim" ? 3600 : 60);
  const fn = action === "daily_box_status"
    ? "daily_reward_box_status_for"
    : action === "daily_box_odds"
    ? "daily_reward_box_odds_for"
    : "claim_daily_reward_box_for";
  const data = asObject(await rpcFor(context, fn, { p_actor_uid: appUid }));
  // The box gate is one claim per Cairo day in the database, so a retried
  // claim returns claimed:false with the same status — idempotent by
  // construction; client_request_id is accepted for symmetry with the
  // other claim actions and needs no dedupe table.
  return action === "daily_box_odds" ? { odds: data } : action === "daily_box_claim"
    ? { claim: data }
    : { status: data };
}

// --- Daily quiz ---------------------------------------------------------------
// Slot/claim/finalize/release/complete/submit are the web RPCs through
// their *_for twins. Tier is derived in the database from membership and
// never accepted from the client; the quiz id is minted here (the web
// mints it in the browser with the same deterministic seed) and the bank
// record, questions and key stay server-side.

const DAILY_TIER_INTERVALS: Record<string, number> = {
  free: 86400,
  gold: 21600,
  diamond: 3600,
};
const DAILY_BANK_SIZE = 10;

function stripDailyPayload(payload: unknown): Record<string, unknown> | null {
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) return null;
  const quiz = { ...(payload as Record<string, unknown>) };
  delete quiz.source_bank_id;
  const questions = Array.isArray(quiz.questions) ? quiz.questions : [];
  quiz.questions = questions.map((question) => {
    if (!question || typeof question !== "object" || Array.isArray(question)) return question;
    const clean = { ...(question as Record<string, unknown>) };
    delete clean.correctIndex;
    delete clean.correct_index;
    delete clean.correctAnswer;
    delete clean.correct_answer;
    delete clean.explanation;
    return clean;
  });
  return quiz;
}

function dailySlotShape(row: Record<string, unknown> | undefined, tier: string): Record<string, unknown> {
  if (!row) return { slot: null, empty: true, tier };
  const quiz = stripDailyPayload(row.quiz_payload);
  return {
    empty: false,
    tier,
    slot: {
      quiz_id: boundedString(row.quiz_id, MAX_QUIZ_ID_LENGTH)
        || boundedString(quiz?.id, MAX_QUIZ_ID_LENGTH) || null,
      quiz,
      refreshing: row.refreshing === true,
      generated_at: row.generated_at ?? null,
      refresh_interval_seconds: Number(row.refresh_interval_seconds ?? DAILY_TIER_INTERVALS[tier] ?? 86400),
      seconds_until_refresh: Number(row.seconds_until_refresh ?? 0),
      next_available_at: row.next_available_at ?? null,
      answered: row.answered_at != null,
    },
  };
}

async function dailyTier(context: ServiceContext, appUid: string): Promise<string> {
  const data = await rpcFor(context, "quizspace_resolve_daily_quiz_tier_for", {
    p_actor_uid: appUid,
  });
  const tier = boundedString(data, 20).toLowerCase();
  return tier in DAILY_TIER_INTERVALS ? tier : "free";
}

async function loadDailyQuizSlot(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "daily_quiz_slot", 120, 60);
  const [tier, data] = await Promise.all([
    dailyTier(context, appUid),
    rpcFor(context, "get_user_daily_quiz_slot_for", { p_actor_uid: appUid }),
  ]);
  return dailySlotShape(asRows(data)[0], tier);
}

/// Claim + finalize in one call: the app never orchestrates the three-step
/// dance, and a finalize failure releases the claim so the slot is not
/// stuck refreshing. A refused claim is not an error — the current slot
/// (answered, cooling down, or already open) comes back as it stands.
async function refreshDailyQuiz(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const lang = boundedString(body.lang, 4).toLowerCase() || "ar";
  if (lang !== "ar" && lang !== "en") throw new Error("validation");
  await parityRateLimit(context, appUid, "daily_quiz_refresh", 6, 3600);
  const tier = await dailyTier(context, appUid);
  const claimed = await rpcFor(context, "claim_user_daily_quiz_refresh_for", {
    p_actor_uid: appUid,
  });
  if (claimed !== true) {
    const data = await rpcFor(context, "get_user_daily_quiz_slot_for", { p_actor_uid: appUid });
    return { ...dailySlotShape(asRows(data)[0], tier), claimed: false };
  }
  const interval = DAILY_TIER_INTERVALS[tier];
  const windowNumber = Math.floor(Date.now() / 1000 / interval);
  const seedText = `${appUid}:${tier}:${windowNumber}`;
  let hash = 0;
  for (let i = 0; i < seedText.length; i++) {
    hash = (hash * 31 + seedText.charCodeAt(i)) >>> 0;
  }
  const quizId = `daily-${appUid}-${windowNumber}-${String(hash % DAILY_BANK_SIZE + 1).padStart(2, "0")}`;
  try {
    await rpcFor(context, "finalize_user_daily_quiz_refresh_for", {
      p_actor_uid: appUid,
      p_quiz_request: { id: quizId, lang },
    });
  } catch (error) {
    await rpcFor(context, "release_user_daily_quiz_refresh_for", { p_actor_uid: appUid })
      .catch(() => undefined);
    throw error;
  }
  const data = await rpcFor(context, "get_user_daily_quiz_slot_for", { p_actor_uid: appUid });
  return { ...dailySlotShape(asRows(data)[0], tier), claimed: true };
}

async function submitDailyQuiz(
  context: ServiceContext,
  appUid: string,
  claims: FirebaseClaims,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const quizId = boundedString(body.quiz_id, MAX_QUIZ_ID_LENGTH);
  if (!/^daily-[A-Za-z0-9-]{8,200}$/.test(quizId)) throw new Error("validation");
  const rawAnswers = body.answers;
  if (!Array.isArray(rawAnswers) || rawAnswers.length > 50) throw new Error("validation");
  const answers = rawAnswers.map((answer) => {
    if (answer === null || answer === undefined) return null;
    if (typeof answer === "number" && Number.isInteger(answer) && answer >= 0 && answer < 8) {
      return answer;
    }
    throw new Error("validation");
  });
  const ratingValue = body.rating == null || body.rating === "" ? null : Number(body.rating);
  const rating = ratingValue !== null && Number.isInteger(ratingValue) &&
      ratingValue >= 1 && ratingValue <= 5
    ? ratingValue
    : null;
  const feedback = boundedString(body.feedback, MAX_FEEDBACK_LENGTH);
  const requestId = boundedString(body.client_request_id, 120);
  if (body.client_request_id !== undefined && requestId.length < 8) {
    throw new Error("validation");
  }
  await parityRateLimit(context, appUid, "daily_quiz_submit", 30, 3600);

  const userResult = await context.client.from("users").select("name").eq("uid", appUid).limit(1);
  const takerName = boundedString(userResult.data?.[0]?.name, MAX_NAME_LENGTH)
    || boundedString(claims.name, MAX_NAME_LENGTH) || "عضو QuizSpace";
  try {
    // Idempotent in the database: a repeat submit of the same daily quiz
    // returns the stored completion with zero new points, so a retry on a
    // flaky network cannot pay twice. The submit also closes the slot
    // (answered + cooldown), which is the complete step.
    const result = asObject(await rpcFor(context, "submit_user_daily_quiz_attempt_for", {
      p_actor_uid: appUid,
      p_quiz_id: quizId,
      p_taker_name: takerName,
      p_answers: answers,
      p_rating: rating,
      p_feedback: feedback,
    }));
    return { result };
  } catch (error) {
    const refusal = rpcRefusal(error);
    if (refusal.includes("Daily quiz is unavailable")) throw new Error("not_found");
    if (refusal.includes("Answer count") || refusal.includes("answers are invalid")) {
      throw new Error("validation");
    }
    throw error;
  }
}

/// The daily payload as the solve screen's quiz_detail shape, for the
/// member whose slot it is. Anyone else's daily id reads as not found:
/// the slot row is the authorization.
async function loadDailyQuizDetails(
  context: ServiceContext,
  appUid: string,
  quizId: string,
): Promise<Record<string, unknown>> {
  const data = await rpcFor(context, "get_user_daily_quiz_slot_for", { p_actor_uid: appUid });
  const row = asRows(data)[0];
  const quiz = stripDailyPayload(row?.quiz_payload);
  if (!quiz || boundedString(quiz.id, MAX_QUIZ_ID_LENGTH) !== quizId || row?.answered_at != null) {
    throw new Error("quiz_not_found");
  }
  return {
    id: quizId,
    title: boundedString(quiz.title, 300) || "التحدي اليومي",
    description: boundedString(quiz.description, MAX_DESCRIPTION_LENGTH),
    questions: Array.isArray(quiz.questions) ? quiz.questions : [],
    category: boundedString(quiz.category, MAX_CATEGORY_LENGTH) || "يومي",
    time_limit: Number(quiz.timeLimit ?? quiz.time_limit ?? 0),
    creator_name: boundedString(quiz.creatorName ?? quiz.creator_name, MAX_NAME_LENGTH),
    total_plays: 0,
    avg_rating: 0,
    distribution_routing: "daily",
    creator_id: "quizspace-daily-bank",
  };
}

/// A daily submit arriving through the solve screen's submit_attempt:
/// answers are option texts there, indices in the daily RPC. Convert
/// against the slot payload's own options, then the same submit as
/// daily_quiz_submit.
async function submitDailyAttemptFromSolve(
  context: ServiceContext,
  appUid: string,
  claims: FirebaseClaims,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const quizId = boundedString(body.quiz_id, MAX_QUIZ_ID_LENGTH);
  const rawAnswers = body.answers;
  if (!Array.isArray(rawAnswers) || rawAnswers.length > 50) {
    throw new Error("invalid_attempt");
  }
  const data = await rpcFor(context, "get_user_daily_quiz_slot_for", { p_actor_uid: appUid });
  const row = asRows(data)[0];
  const quiz = stripDailyPayload(row?.quiz_payload);
  const questions = Array.isArray(quiz?.questions) ? quiz.questions : [];
  if (!quiz || boundedString(quiz.id, MAX_QUIZ_ID_LENGTH) !== quizId ||
      questions.length === 0 || rawAnswers.length !== questions.length) {
    // The slot may already be answered (a retried save): the daily RPC
    // returns the stored completion, so let it decide with index answers
    // when the client already sent indices.
    const indexAnswers = rawAnswers.map((answer) =>
      typeof answer === "number" && Number.isInteger(answer) ? answer : null);
    const retried = await submitDailyQuiz(context, appUid, claims, {
      quiz_id: quizId,
      answers: indexAnswers,
      rating: body.rating,
      feedback: body.feedback,
    });
    return retried.result as Record<string, unknown>;
  }
  const answers = questions.map((rawQuestion, index) => {
    const question = (rawQuestion ?? {}) as Record<string, unknown>;
    const options = Array.isArray(question.options)
      ? question.options.map((option) => boundedString(option, MAX_OPTION_LENGTH))
      : [];
    const submitted = rawAnswers[index];
    if (submitted === null || submitted === undefined || submitted === "") return null;
    if (typeof submitted === "number" && Number.isInteger(submitted)) {
      return submitted >= 0 && submitted < options.length ? submitted : null;
    }
    const answerIndex = options.indexOf(boundedString(submitted, MAX_OPTION_LENGTH));
    return answerIndex >= 0 ? answerIndex : null;
  });
  const submitted = await submitDailyQuiz(context, appUid, claims, {
    quiz_id: quizId,
    answers,
    rating: body.rating,
    feedback: body.feedback,
  });
  return submitted.result as Record<string, unknown>;
}

/// The daily review in the solve screen's quiz_review shape. The key is
/// read only after this member's completion row exists — the same gate
/// the submit RPC's correct_answers uses.
async function loadDailyQuizReview(
  context: ServiceContext,
  appUid: string,
  quizId: string,
): Promise<Record<string, unknown>> {
  const completion = await context.client
    .from("daily_quiz_completions")
    .select("id, quiz_title")
    .eq("user_id", appUid)
    .eq("quiz_id", quizId)
    .maybeSingle();
  if (completion.error || !completion.data) throw new Error("attempt_required");
  const bankId = `daily-bank-${quizId.slice(-2)}`;
  const [keysResult, bankResult] = await Promise.all([
    context.client
      .from("daily_quiz_answer_keys")
      .select("question_number, correct_index, explanation_ar")
      .eq("bank_id", bankId)
      .order("question_number"),
    context.client
      .from("daily_quiz_bank")
      .select("questions")
      .eq("id", bankId)
      .maybeSingle(),
  ]);
  if (keysResult.error) throw new Error("conflict");
  const bankQuestions = Array.isArray(bankResult.data?.questions)
    ? bankResult.data.questions as Record<string, unknown>[]
    : [];
  const questions = ((keysResult.data ?? []) as Record<string, unknown>[]).map((key) => {
    const position = Number(key.question_number ?? 0);
    const bankQuestion = bankQuestions[position - 1] ?? {};
    const options = Array.isArray(bankQuestion.options) ? bankQuestion.options : [];
    const correctIndex = Number(key.correct_index ?? -1);
    return {
      position,
      type: boundedString(bankQuestion.type, 20) || "mcq",
      correct_index: correctIndex,
      correct_answer: correctIndex >= 0 && correctIndex < options.length
        ? boundedString(options[correctIndex], MAX_OPTION_LENGTH)
        : "",
      explanation: boundedString(key.explanation_ar, MAX_EXPLANATION_LENGTH),
    };
  });
  return {
    quiz_id: quizId,
    quiz_title: boundedString(completion.data.quiz_title, 300),
    questions,
  };
}


/// ---------------------------------------------------------------------------
/// Parity Pack 3 (core) — classrooms: list, create, join by code, leave,
/// delete, workspace snapshot, discussion, announcements, members,
/// settings.
///
/// The web (src/components/Classrooms.tsx) does direct table access under
/// RLS; the app has no Supabase session, so these actions do the same
/// reads/writes with the service role and re-check membership and role
/// here on every call — RLS protects nothing the Edge touches. The
/// actor is always the uid resolved from the Firebase token; a uid in
/// the body is only ever a target (the member being removed).
///
/// Discussion bodies arrive and leave exactly as stored: the web wire
/// format E2EE::AES-GCM::<iv>::<ciphertext> (src/lib/encryption.ts),
/// sealed and opened on the device. The server validates the shape and
/// size and never sees plaintext. No migration is needed for this pack:
/// the tables exist, join/presence/reaction are plain scoped writes
/// here (the web RPCs are auth.uid()-bound), and the announcement
/// reaction uses the existing atomic add_announcement_reaction RPC
/// after the membership check, with a scoped read-modify-write fallback
/// if that RPC is not callable by the service role.
/// ---------------------------------------------------------------------------

const CLASSROOM_CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
const CLASSROOM_CODE_PATTERN = /^[A-Z0-9_-]{3,64}$/;
const CLASSROOM_WIRE_PATTERN =
  /^E2EE::AES-GCM::[A-Za-z0-9+/]{16}={0,2}::[A-Za-z0-9+/=]+$/;
const CLASSROOM_REACTIONS = new Set(["\u{1F44D}", "\u{2764}\u{FE0F}", "\u{1F4A1}"]);
const CLASSROOM_PRIORITIES = new Set(["general", "important", "urgent"]);
const CLASSROOM_COLUMNS =
  "id, name, code, created_by, creator_name, allow_student_messages, allow_student_media, created_at";

type ClassroomRow = Record<string, unknown> & {
  id: string;
  created_by: string;
};

/// The member's display name/photo from their own users row, for the
/// denormalised *_name columns the web writes.
async function classroomActorProfile(
  context: ServiceContext,
  appUid: string,
): Promise<{ name: string; photo: string }> {
  const result = await context.client
    .from("users").select("name, photo_url").eq("uid", appUid).maybeSingle();
  if (result.error || !result.data) throw new Error("profile_not_found");
  return {
    name: boundedString(result.data.name, MAX_NAME_LENGTH) || "عضو QuizSpace",
    photo: boundedString(result.data.photo_url, MAX_PHOTO_LENGTH),
  };
}

function classroomShape(
  row: Record<string, unknown>,
  myRole: string,
  memberCount: number,
): Record<string, unknown> {
  return {
    id: row.id,
    name: row.name ?? "",
    code: row.code ?? "",
    created_by: row.created_by ?? "",
    creator_name: row.creator_name ?? "",
    allow_student_messages: row.allow_student_messages !== false,
    allow_student_media: row.allow_student_media !== false,
    created_at: row.created_at ?? null,
    my_role: myRole,
    member_count: memberCount,
  };
}

/// Loads a classroom and the actor's standing in it. Throws
/// classroom_not_found when the id names nothing, classroom_forbidden
/// when the actor is neither creator nor enrolled — the two are kept
/// distinct because the app words them differently, and classroom ids
/// are unguessable uuids, so the distinction leaks nothing useful.
async function requireClassroomMember(
  context: ServiceContext,
  appUid: string,
  classId: string,
): Promise<{ classroom: ClassroomRow; role: string }> {
  if (!classId) throw new Error("validation");
  const found = await context.client
    .from("classrooms").select(CLASSROOM_COLUMNS).eq("id", classId).maybeSingle();
  if (found.error) throw new Error("not_available");
  if (!found.data) throw new Error("classroom_not_found");
  const classroom = found.data as ClassroomRow;
  if (classroom.created_by === appUid) return { classroom, role: "creator" };
  const enrolled = await context.client
    .from("classroom_students").select("role")
    .eq("class_id", classId).eq("student_id", appUid).maybeSingle();
  if (enrolled.error) throw new Error("not_available");
  if (!enrolled.data) throw new Error("classroom_forbidden");
  const role = boundedString(enrolled.data.role, 40) === "co-moderator"
    ? "co-moderator"
    : "student";
  return { classroom, role };
}

async function requireClassroomCreator(
  context: ServiceContext,
  appUid: string,
  classId: string,
): Promise<ClassroomRow> {
  const { classroom, role } = await requireClassroomMember(context, appUid, classId);
  if (role !== "creator") throw new Error("classroom_forbidden");
  return classroom;
}

/// Member counts for a set of classrooms, one query. The creator counts
/// as a member in the app's list (the web counts enrolled students;
/// «عدد الأعضاء» including the teacher is the honest phone number).
async function classroomMemberCounts(
  context: ServiceContext,
  classIds: string[],
): Promise<Map<string, number>> {
  const counts = new Map<string, number>();
  if (classIds.length === 0) return counts;
  const rows = await context.client
    .from("classroom_students").select("class_id").in("class_id", classIds).limit(5000);
  if (rows.error) return counts;
  for (const row of (rows.data ?? []) as Record<string, unknown>[]) {
    const id = boundedString(row.class_id, 200);
    counts.set(id, (counts.get(id) ?? 0) + 1);
  }
  return counts;
}

/// Best-effort inbox rows for the other members (announcement/message).
/// The body never carries message plaintext — the server does not have
/// it. A failure here never fails the write that already landed.
async function notifyClassroomMembers(
  context: ServiceContext,
  classroom: ClassroomRow,
  appUid: string,
  title: string,
  body: string,
  senderName: string,
): Promise<void> {
  try {
    const members = await context.client
      .from("classroom_students").select("student_id")
      .eq("class_id", classroom.id).limit(500);
    if (members.error) return;
    const recipients = new Set<string>();
    for (const row of (members.data ?? []) as Record<string, unknown>[]) {
      const id = boundedString(row.student_id, MAX_UID_LENGTH);
      if (id && id !== appUid) recipients.add(id);
    }
    if (classroom.created_by !== appUid) recipients.add(classroom.created_by);
    if (recipients.size === 0) return;
    await context.client.from("notifications").insert(
      [...recipients].map((userId) => ({
        id: `notif-${crypto.randomUUID()}`,
        user_id: userId,
        type: "info",
        title,
        body,
        sender_name: senderName,
        link: "#/dashboard/classrooms",
        is_read: false,
      })),
    );
  } catch (_) {
    // Inbox fan-out is best-effort; push is a separate pipeline.
  }
}

async function loadClassrooms(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "classrooms_list", 120, 60);
  const [created, enrolled] = await Promise.all([
    context.client.from("classrooms").select(CLASSROOM_COLUMNS)
      .eq("created_by", appUid).order("created_at", { ascending: false }).limit(100),
    context.client.from("classroom_students").select("class_id, role")
      .eq("student_id", appUid).limit(200),
  ]);
  if (created.error || enrolled.error) throw new Error("not_available");
  const roleByClass = new Map<string, string>();
  for (const row of (enrolled.data ?? []) as Record<string, unknown>[]) {
    roleByClass.set(
      boundedString(row.class_id, 200),
      boundedString(row.role, 40) === "co-moderator" ? "co-moderator" : "student",
    );
  }
  const createdRows = (created.data ?? []) as Record<string, unknown>[];
  const createdIds = new Set(createdRows.map((row) => boundedString(row.id, 200)));
  const joinedIds = [...roleByClass.keys()].filter((id) => id && !createdIds.has(id));
  let joinedRows: Record<string, unknown>[] = [];
  if (joinedIds.length > 0) {
    const joined = await context.client.from("classrooms").select(CLASSROOM_COLUMNS)
      .in("id", joinedIds).order("created_at", { ascending: false });
    if (joined.error) throw new Error("not_available");
    joinedRows = (joined.data ?? []) as Record<string, unknown>[];
  }
  const all = [...createdRows, ...joinedRows];
  const counts = await classroomMemberCounts(
    context,
    all.map((row) => boundedString(row.id, 200)),
  );
  return {
    classrooms: all.map((row) => {
      const id = boundedString(row.id, 200);
      const role = createdIds.has(id) ? "creator" : (roleByClass.get(id) ?? "student");
      return classroomShape(row, role, (counts.get(id) ?? 0) + 1);
    }),
  };
}

function generateClassroomCode(): string {
  const values = new Uint32Array(6);
  crypto.getRandomValues(values);
  return [...values]
    .map((value) => CLASSROOM_CODE_ALPHABET[value % CLASSROOM_CODE_ALPHABET.length])
    .join("");
}

async function createClassroom(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const name = boundedString(body.name, 120);
  if (name.length < 2) throw new Error("validation");
  await parityRateLimit(context, appUid, "classroom_create", 5, 86400);
  // Abuse ceiling the web does not have: 20 classrooms per member total.
  const existing = await context.client.from("classrooms")
    .select("id", { count: "exact", head: true }).eq("created_by", appUid);
  if (existing.error) throw new Error("not_available");
  if ((existing.count ?? 0) >= 20) throw new Error("classroom_limit");
  const actor = await classroomActorProfile(context, appUid);
  // Server-generated code (the web generates client-side) with collision
  // retry; the code column is unique in practice, checked here because
  // the baseline schema carries no unique index on it.
  for (let attempt = 0; attempt < 8; attempt++) {
    const code = generateClassroomCode();
    const clash = await context.client.from("classrooms")
      .select("id").eq("code", code).maybeSingle();
    if (clash.data) continue;
    const inserted = await context.client.from("classrooms").insert({
      id: crypto.randomUUID(),
      name,
      code,
      created_by: appUid,
      creator_name: actor.name,
      allow_student_messages: true,
      allow_student_media: true,
    }).select(CLASSROOM_COLUMNS).single();
    if (!inserted.error && inserted.data) {
      return { classroom: classroomShape(inserted.data, "creator", 1) };
    }
    if (inserted.error?.code !== "23505") throw new Error("not_available");
  }
  throw new Error("conflict");
}

async function joinClassroom(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const code = boundedString(body.code, 64).toUpperCase();
  if (!CLASSROOM_CODE_PATTERN.test(code)) throw new Error("classroom_code_invalid");
  // Code-guessing ceiling: 10 a minute, 50 a day, per member.
  await parityRateLimit(context, appUid, "classroom_join", 10, 60);
  await parityRateLimit(context, appUid, "classroom_join_day", 50, 86400);
  const found = await context.client.from("classrooms").select(CLASSROOM_COLUMNS)
    .ilike("code", code.replace(/[%_\\]/g, (match) => `\\${match}`)).maybeSingle();
  if (found.error) throw new Error("not_available");
  if (!found.data) throw new Error("classroom_code_invalid");
  const classroom = found.data as ClassroomRow;
  if (classroom.created_by === appUid) {
    const counts = await classroomMemberCounts(context, [classroom.id]);
    return {
      classroom: classroomShape(classroom, "creator", (counts.get(classroom.id) ?? 0) + 1),
    };
  }
  const actor = await classroomActorProfile(context, appUid);
  const existing = await context.client.from("classroom_students").select("id, role")
    .eq("class_id", classroom.id).eq("student_id", appUid).maybeSingle();
  if (existing.error) throw new Error("not_available");
  let role = "student";
  if (existing.data) {
    role = boundedString(existing.data.role, 40) === "co-moderator"
      ? "co-moderator"
      : "student";
    await context.client.from("classroom_students")
      .update({ last_active: new Date().toISOString() })
      .eq("id", existing.data.id);
  } else {
    const inserted = await context.client.from("classroom_students").insert({
      id: crypto.randomUUID(),
      class_id: classroom.id,
      class_code: classroom.code,
      student_id: appUid,
      student_name: actor.name,
      student_photo: actor.photo || null,
      joined_at: new Date().toISOString(),
      last_active: new Date().toISOString(),
    });
    // A raced double-join hits the (class_id, student_id) unique pair;
    // that is a success, not an error.
    if (inserted.error && inserted.error.code !== "23505") {
      throw new Error("not_available");
    }
  }
  const counts = await classroomMemberCounts(context, [classroom.id]);
  return {
    classroom: classroomShape(classroom, role, (counts.get(classroom.id) ?? 0) + 1),
  };
}

async function leaveClassroom(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  await parityRateLimit(context, appUid, "classroom_leave", 30, 3600);
  const { role } = await requireClassroomMember(context, appUid, classId);
  // The creator's door is delete; leaving would orphan the classroom.
  if (role === "creator") throw new Error("classroom_forbidden");
  const removed = await context.client.from("classroom_students").delete()
    .eq("class_id", classId).eq("student_id", appUid).select("id");
  if (removed.error) throw new Error("not_available");
  return { left: (removed.data?.length ?? 0) > 0 };
}

async function deleteClassroom(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  await parityRateLimit(context, appUid, "classroom_delete", 10, 3600);
  await requireClassroomCreator(context, appUid, classId);
  // Child rows cascade on the FKs, exactly as the web's delete relies on.
  const removed = await context.client.from("classrooms").delete()
    .eq("id", classId).eq("created_by", appUid).select("id");
  if (removed.error) throw new Error("not_available");
  return { deleted: (removed.data?.length ?? 0) > 0 };
}

async function loadClassroomWorkspace(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  await parityRateLimit(context, appUid, "classroom_workspace", 120, 60);
  const { classroom, role } = await requireClassroomMember(context, appUid, classId);
  const [members, announcements, quizzes, assignments, files, lessons] =
    await Promise.all([
      context.client.from("classroom_students")
        .select("student_id, student_name, student_photo, role, joined_at, last_active, completed_quizzes, avg_score")
        .eq("class_id", classId).order("joined_at", { ascending: true }).limit(500),
      context.client.from("classroom_announcements")
        .select("id, content, priority, posted_by_name, posted_at, reactions")
        .eq("class_id", classId).order("posted_at", { ascending: false }).limit(100),
      context.client.from("quizzes").select("id", { count: "exact", head: true })
        .eq("classroom_id", classId),
      context.client.from("classroom_assignments")
        .select("id", { count: "exact", head: true }).eq("class_id", classId),
      context.client.from("classroom_shared_files")
        .select("id", { count: "exact", head: true }).eq("class_id", classId),
      context.client.from("classroom_lesson_videos")
        .select("id", { count: "exact", head: true }).eq("class_id", classId),
    ]);
  if (members.error || announcements.error) throw new Error("not_available");
  const memberRows = (members.data ?? []) as Record<string, unknown>[];
  // The creator heads the roster (they hold no student row on the web).
  const creatorProfile = await context.client.from("users")
    .select("name, photo_url").eq("uid", classroom.created_by).maybeSingle();
  const roster = [
    {
      student_id: classroom.created_by,
      student_name: boundedString(creatorProfile.data?.name, MAX_NAME_LENGTH) ||
        boundedString(classroom.creator_name, MAX_NAME_LENGTH),
      student_photo: boundedString(creatorProfile.data?.photo_url, MAX_PHOTO_LENGTH),
      role: "creator",
      joined_at: classroom.created_at ?? null,
      last_active: null,
      completed_quizzes: 0,
      avg_score: 0,
      is_me: classroom.created_by === appUid,
    },
    ...memberRows
      .filter((row) => boundedString(row.student_id, MAX_UID_LENGTH) !== classroom.created_by)
      .map((row) => ({
        ...row,
        role: boundedString(row.role, 40) === "co-moderator" ? "co-moderator" : "student",
        is_me: boundedString(row.student_id, MAX_UID_LENGTH) === appUid,
      })),
  ];
  return {
    classroom: classroomShape(classroom, role, roster.length),
    members: roster,
    announcements: announcements.data ?? [],
    counts: {
      quizzes: quizzes.error ? 0 : (quizzes.count ?? 0),
      assignments: assignments.error ? 0 : (assignments.count ?? 0),
      files: files.error ? 0 : (files.count ?? 0),
      lessons: lessons.error ? 0 : (lessons.count ?? 0),
    },
  };
}

async function loadClassroomMessages(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  const requested = Number(body.limit);
  const limit = Number.isInteger(requested)
    ? Math.min(Math.max(requested, 1), 100)
    : 60;
  const before = boundedString(body.before, 64);
  if (before && Number.isNaN(Date.parse(before))) throw new Error("validation");
  await parityRateLimit(context, appUid, "classroom_messages_list", 240, 60);
  await requireClassroomMember(context, appUid, classId);
  let query = context.client.from("classroom_messages")
    .select("id, sender_id, sender_name, encrypted_text, created_at")
    .eq("classroom_id", classId)
    .order("created_at", { ascending: false })
    .limit(limit + 1);
  if (before) query = query.lt("created_at", before);
  const result = await query;
  if (result.error) throw new Error("not_available");
  const rows = (result.data ?? []) as Record<string, unknown>[];
  const hasMore = rows.length > limit;
  const page = rows.slice(0, limit).reverse();
  return {
    messages: page.map((row) => ({
      ...row,
      is_mine: boundedString(row.sender_id, MAX_UID_LENGTH) === appUid,
    })),
    has_more: hasMore,
  };
}

async function sendClassroomMessage(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  const encryptedText = typeof body.encrypted_text === "string"
    ? body.encrypted_text
    : "";
  if (
    encryptedText.length > 8192 || !CLASSROOM_WIRE_PATTERN.test(encryptedText)
  ) {
    throw new Error("validation");
  }
  await parityRateLimit(context, appUid, "classroom_message_send", 30, 60);
  const { classroom, role } = await requireClassroomMember(context, appUid, classId);
  const canSend = role === "creator" || role === "co-moderator" ||
    classroom.allow_student_messages !== false;
  if (!canSend) throw new Error("classroom_messages_closed");
  const actor = await classroomActorProfile(context, appUid);
  const inserted = await context.client.from("classroom_messages").insert({
    id: crypto.randomUUID(),
    classroom_id: classId,
    sender_id: appUid,
    sender_name: actor.name,
    encrypted_text: encryptedText,
  }).select("id, sender_id, sender_name, encrypted_text, created_at").single();
  if (inserted.error || !inserted.data) throw new Error("not_available");
  await notifyClassroomMembers(
    context,
    classroom,
    appUid,
    `رسالة جديدة في ${boundedString(classroom.name, 120)}`,
    `${actor.name} بعت رسالة في مناقشة الفصل.`,
    actor.name,
  );
  return { message: { ...inserted.data, is_mine: true } };
}

async function touchClassroomPresence(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  // The web beats every 60s; 2 a minute leaves headroom and no more.
  await parityRateLimit(context, appUid, "classroom_presence", 2, 60);
  const { role } = await requireClassroomMember(context, appUid, classId);
  if (role === "creator") return { touched: true };
  const updated = await context.client.from("classroom_students")
    .update({ last_active: new Date().toISOString() })
    .eq("class_id", classId).eq("student_id", appUid).select("id");
  if (updated.error) throw new Error("not_available");
  return { touched: (updated.data?.length ?? 0) > 0 };
}

async function createClassroomAnnouncement(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  const content = boundedString(body.content, 2000);
  const priority = boundedString(body.priority, 20) || "general";
  if (!content || !CLASSROOM_PRIORITIES.has(priority)) {
    throw new Error("validation");
  }
  await parityRateLimit(context, appUid, "classroom_announcement_create", 20, 86400);
  const classroom = await requireClassroomCreator(context, appUid, classId);
  const actor = await classroomActorProfile(context, appUid);
  const inserted = await context.client.from("classroom_announcements").insert({
    id: crypto.randomUUID(),
    class_id: classId,
    content,
    priority,
    posted_by: appUid,
    posted_by_name: actor.name,
    reactions: { "\u{1F44D}": 0, "\u{2764}\u{FE0F}": 0, "\u{1F4A1}": 0 },
  }).select("id, content, priority, posted_by_name, posted_at, reactions").single();
  if (inserted.error || !inserted.data) throw new Error("not_available");
  await notifyClassroomMembers(
    context,
    classroom,
    appUid,
    `إعلان جديد في ${boundedString(classroom.name, 120)}`,
    content.slice(0, 160),
    actor.name,
  );
  return { announcement: inserted.data };
}

async function reactToClassroomAnnouncement(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const announcementId = boundedString(body.announcement_id, 200);
  const emoji = typeof body.emoji === "string" ? body.emoji : "";
  if (!announcementId || !CLASSROOM_REACTIONS.has(emoji)) {
    throw new Error("validation");
  }
  await parityRateLimit(context, appUid, "classroom_announcement_react", 60, 60);
  const found = await context.client.from("classroom_announcements")
    .select("id, class_id, reactions").eq("id", announcementId).maybeSingle();
  if (found.error) throw new Error("not_available");
  if (!found.data) throw new Error("classroom_not_found");
  await requireClassroomMember(
    context,
    appUid,
    boundedString(found.data.class_id, 200),
  );
  // The web's atomic increment; if the service role cannot execute it,
  // fall back to a scoped read-modify-write (reactions are counts, a
  // rare lost increment under a race is the web's pre-RPC behaviour).
  const rpc = await context.client.rpc("add_announcement_reaction", {
    p_announcement_id: announcementId,
    p_emoji: emoji,
  });
  if (!rpc.error && rpc.data && typeof rpc.data === "object") {
    return { reactions: rpc.data };
  }
  const current = (found.data.reactions ?? {}) as Record<string, unknown>;
  const next = {
    ...current,
    [emoji]: (Number(current[emoji]) || 0) + 1,
  };
  const updated = await context.client.from("classroom_announcements")
    .update({ reactions: next }).eq("id", announcementId)
    .select("reactions").single();
  if (updated.error || !updated.data) throw new Error("not_available");
  return { reactions: updated.data.reactions ?? next };
}

async function removeClassroomMember(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  const studentId = boundedString(body.student_id, MAX_UID_LENGTH);
  if (!studentId || studentId === appUid) throw new Error("validation");
  await parityRateLimit(context, appUid, "classroom_member_remove", 30, 3600);
  await requireClassroomCreator(context, appUid, classId);
  const removed = await context.client.from("classroom_students").delete()
    .eq("class_id", classId).eq("student_id", studentId).select("id");
  if (removed.error) throw new Error("not_available");
  if ((removed.data?.length ?? 0) === 0) throw new Error("classroom_not_found");
  return { removed: true };
}

async function updateClassroomSettings(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  const patch: Record<string, unknown> = {};
  if (typeof body.allow_student_messages === "boolean") {
    patch.allow_student_messages = body.allow_student_messages;
  }
  if (typeof body.allow_student_media === "boolean") {
    patch.allow_student_media = body.allow_student_media;
  }
  if (Object.keys(patch).length === 0) throw new Error("validation");
  await parityRateLimit(context, appUid, "classroom_settings", 30, 3600);
  const classroom = await requireClassroomCreator(context, appUid, classId);
  const updated = await context.client.from("classrooms").update(patch)
    .eq("id", classId).eq("created_by", appUid)
    .select(CLASSROOM_COLUMNS).single();
  if (updated.error || !updated.data) throw new Error("not_available");
  const counts = await classroomMemberCounts(context, [classroom.id]);
  return {
    classroom: classroomShape(
      updated.data,
      "creator",
      (counts.get(classroom.id) ?? 0) + 1,
    ),
  };
}



/// ---------------------------------------------------------------------------
/// Parity Pack 3 (workspace tabs) — quizzes, assignments, challenges +
/// season, files, attendance, grades, calendar, analytics, lessons.
///
/// Same contract as the core pack: the web does direct table access under
/// RLS, so every action here re-checks membership and role with the
/// service role, scopes writes by the resolved uid, validates like the
/// web's own forms and table checks, and answers typed error codes the
/// app words in Arabic. Where the web notifies (assignment published,
/// file shared, quiz assigned to the class) an inbox row lands for the
/// other members; where it does not (submit, grade, attendance, lesson,
/// challenge) none is invented.
///
/// Deliberate honesties, matching what the web really does:
/// - Shared files are a metadata registry on the web (name/size/type, no
///   storage object). The app registers the same metadata and labels it;
///   a row that carries a url (link shares) opens that url.
/// - The web calendar is a 30-day mockup and its analytics charts are
///   hardcoded. Here both are read models over the class's real rows
///   (due dates, lesson dates, challenge ends; completions, submissions,
///   attendance), computed server-side from bounded queries.
/// - Challenges are collaborative with no peer ranking (the web panel
///   shows only your own contribution); the season likewise has no
///   leaderboard. Claim payouts stay atomic in Postgres through the
///   *_for twins (20261213230000); until that migration lands, claims
///   answer not_available instead of faking a grant.
/// ---------------------------------------------------------------------------

const CLASSROOM_FILE_TYPES = new Set(["pdf", "image", "docx", "link"]);
const CLASSROOM_ATTENDANCE_STATUSES = new Set([
  "present",
  "late",
  "absent",
  "excused",
]);
const CLASSROOM_DATE_PATTERN = /^\d{4}-\d{2}-\d{2}$/;
const CLASSROOM_UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function classroomNumber(value: unknown): number {
  const parsed = typeof value === "number" ? value : Number(value);
  return Number.isFinite(parsed) ? parsed : 0;
}

/// A real calendar date in YYYY-MM-DD, not just the shape (2026-02-31
/// must not reach a date column and come back as a server error).
function classroomDate(value: unknown): string {
  const text = boundedString(value, 10);
  if (!CLASSROOM_DATE_PATTERN.test(text)) return "";
  const parsed = new Date(`${text}T00:00:00Z`);
  if (Number.isNaN(parsed.getTime())) return "";
  return parsed.toISOString().slice(0, 10) === text ? text : "";
}

function classroomHttpUrl(value: unknown): string {
  const text = boundedString(value, 1000);
  if (!/^https?:\/\/[^\s]+$/i.test(text)) return "";
  try {
    const url = new URL(text);
    return url.protocol === "http:" || url.protocol === "https:" ? text : "";
  } catch (_) {
    return "";
  }
}

/// The roster's student rows (the creator holds none), one query.
async function classroomStudentRows(
  context: ServiceContext,
  classId: string,
): Promise<Record<string, unknown>[]> {
  const result = await context.client.from("classroom_students")
    .select("student_id, student_name, student_photo, role, completed_quizzes, avg_score")
    .eq("class_id", classId).order("joined_at", { ascending: true }).limit(500);
  if (result.error) throw new Error("not_available");
  return (result.data ?? []) as Record<string, unknown>[];
}

/// Quizzes linked to the class, question bodies counted and dropped —
/// the tab prints counts, never the key.
async function classroomQuizRows(
  context: ServiceContext,
  classId: string,
): Promise<Record<string, unknown>[]> {
  const result = await context.client.from("quizzes")
    .select("id, title, description, category, time_limit, avg_rating, total_plays, creator_id, creator_name, questions, created_at")
    .eq("classroom_id", classId).order("created_at", { ascending: false })
    .limit(100);
  if (result.error) throw new Error("not_available");
  return ((result.data ?? []) as Record<string, unknown>[]).map((row) => {
    const { questions, ...rest } = row;
    return {
      ...rest,
      question_count: Array.isArray(questions) ? questions.length : 0,
    };
  });
}

/// Completions for a set of quizzes, bounded. The class tabs aggregate
/// these in the Edge instead of the web's per-quiz N+1 progress calls.
async function classroomCompletions(
  context: ServiceContext,
  quizIds: string[],
): Promise<Record<string, unknown>[]> {
  if (quizIds.length === 0) return [];
  const result = await context.client.from("completions")
    .select("id, quiz_id, taker_id, taker_name, score, total_questions, created_at")
    .in("quiz_id", quizIds).order("created_at", { ascending: false })
    .limit(5000);
  if (result.error) throw new Error("not_available");
  return (result.data ?? []) as Record<string, unknown>[];
}

async function loadClassroomQuizzes(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  await parityRateLimit(context, appUid, "classroom_quizzes", 120, 60);
  const { role } = await requireClassroomMember(context, appUid, classId);
  const quizzes = await classroomQuizRows(context, classId);
  const quizIds = quizzes.map((quiz) => boundedString(quiz.id, 200));
  const completions = await classroomCompletions(context, quizIds);

  // My best attempt per quiz, for the solved pill on each card.
  const mine = new Map<string, Record<string, unknown>>();
  for (const row of completions) {
    if (boundedString(row.taker_id, MAX_UID_LENGTH) !== appUid) continue;
    const quizId = boundedString(row.quiz_id, 200);
    const previous = mine.get(quizId);
    if (
      !previous ||
      classroomNumber(row.score) > classroomNumber(previous.score)
    ) {
      mine.set(quizId, row);
    }
  }

  const payload: Record<string, unknown> = {
    quizzes: quizzes.map((quiz) => {
      const own = mine.get(boundedString(quiz.id, 200));
      return {
        ...quiz,
        my_score: own ? classroomNumber(own.score) : null,
        my_total: own ? classroomNumber(own.total_questions) : null,
        my_attempts: completions.filter((row) =>
          boundedString(row.quiz_id, 200) === boundedString(quiz.id, 200) &&
          boundedString(row.taker_id, MAX_UID_LENGTH) === appUid
        ).length,
      };
    }),
  };

  if (role === "creator") {
    // The web's teacher report (get_teacher_quiz_progress), aggregated
    // here over the same rows: per quiz, every enrolled student with
    // their best completion or «لم يحل».
    const students = await classroomStudentRows(context, classId);
    payload.progress = quizzes.map((quiz) => {
      const quizId = boundedString(quiz.id, 200);
      const rows = students.map((student) => {
        const studentId = boundedString(student.student_id, MAX_UID_LENGTH);
        const attempts = completions.filter((row) =>
          boundedString(row.quiz_id, 200) === quizId &&
          boundedString(row.taker_id, MAX_UID_LENGTH) === studentId
        );
        const best = attempts.reduce<Record<string, unknown> | null>(
          (top, row) =>
            !top || classroomNumber(row.score) > classroomNumber(top.score)
              ? row
              : top,
          null,
        );
        return {
          student_id: studentId,
          student_name: boundedString(student.student_name, MAX_NAME_LENGTH) ||
            "طالب",
          completed: best !== null,
          score: best ? classroomNumber(best.score) : null,
          total_questions: best
            ? classroomNumber(best.total_questions)
            : null,
          attempts_count: attempts.length,
        };
      });
      return { quiz_id: quizId, rows };
    });
    // Own quizzes that can still be assigned to this class.
    const own = await context.client.from("quizzes")
      .select("id, title, category, classroom_id, questions, created_at")
      .eq("creator_id", appUid).order("created_at", { ascending: false })
      .limit(100);
    payload.assignable = own.error
      ? []
      : ((own.data ?? []) as Record<string, unknown>[])
        .filter((row) => boundedString(row.classroom_id, 200) !== classId)
        .map((row) => {
          const { questions, ...rest } = row;
          return {
            ...rest,
            question_count: Array.isArray(questions) ? questions.length : 0,
          };
        });
  }
  return payload;
}

/// Assigns one of the teacher's own quizzes to their class — the web
/// does this from the creator's destination picker; the phone also
/// offers it from the quizzes tab. Both sides must be the actor's.
async function assignClassroomQuiz(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  const quizId = boundedString(body.quiz_id, 200);
  if (!quizId) throw new Error("validation");
  await parityRateLimit(context, appUid, "classroom_quiz_assign", 30, 3600);
  const classroom = await requireClassroomCreator(context, appUid, classId);
  const found = await context.client.from("quizzes")
    .select("id, title, creator_id").eq("id", quizId).maybeSingle();
  if (found.error) throw new Error("not_available");
  if (!found.data) throw new Error("not_found");
  if (boundedString(found.data.creator_id, MAX_UID_LENGTH) !== appUid) {
    throw new Error("classroom_forbidden");
  }
  const updated = await context.client.from("quizzes")
    .update({ classroom_id: classId, distribution_routing: "classroom" })
    .eq("id", quizId).eq("creator_id", appUid).select("id").single();
  if (updated.error || !updated.data) throw new Error("not_available");
  const actor = await classroomActorProfile(context, appUid);
  await notifyClassroomMembers(
    context,
    classroom,
    appUid,
    `اختبار جديد في ${boundedString(classroom.name, 120)}`,
    `${actor.name} عيّن اختبار «${boundedString(found.data.title, 140)}» للفصل.`,
    actor.name,
  );
  return { assigned: true, quiz_id: quizId };
}

async function loadClassroomAssignments(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  await parityRateLimit(context, appUid, "classroom_assignments", 120, 60);
  const { role } = await requireClassroomMember(context, appUid, classId);
  const assignments = await context.client.from("classroom_assignments")
    .select("id, class_id, title, description, due_date, max_points, creator_name, created_at")
    .eq("class_id", classId).order("created_at", { ascending: false })
    .limit(200);
  if (assignments.error) throw new Error("not_available");
  const rows = (assignments.data ?? []) as Record<string, unknown>[];
  const ids = rows.map((row) => boundedString(row.id, 200));
  let submissions: Record<string, unknown>[] = [];
  if (ids.length > 0) {
    // The web's RLS shape: the teacher reads every submission, a
    // student reads only their own.
    let query = context.client.from("classroom_submissions")
      .select("id, assignment_id, student_id, student_name, content, submitted_at, grade, feedback, graded_at")
      .in("assignment_id", ids).order("submitted_at", { ascending: false })
      .limit(2000);
    if (role !== "creator") query = query.eq("student_id", appUid);
    const result = await query;
    if (result.error) throw new Error("not_available");
    submissions = (result.data ?? []) as Record<string, unknown>[];
  }
  return { assignments: rows, submissions };
}

async function createClassroomAssignment(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  const title = boundedString(body.title, 200);
  const description = boundedString(body.description, 4000);
  const dueDate = classroomDate(body.due_date) ||
    new Date(Date.now() + 7 * 24 * 3600 * 1000).toISOString().slice(0, 10);
  const maxPoints = Math.round(classroomNumber(body.max_points)) || 100;
  if (!title || maxPoints < 1 || maxPoints > 10000) {
    throw new Error("validation");
  }
  await parityRateLimit(context, appUid, "classroom_assignment_create", 20, 86400);
  const classroom = await requireClassroomCreator(context, appUid, classId);
  const actor = await classroomActorProfile(context, appUid);
  const inserted = await context.client.from("classroom_assignments").insert({
    id: crypto.randomUUID(),
    class_id: classId,
    title,
    description,
    due_date: dueDate,
    max_points: maxPoints,
    created_by: appUid,
    creator_name: actor.name,
  }).select("id, class_id, title, description, due_date, max_points, creator_name, created_at").single();
  if (inserted.error || !inserted.data) throw new Error("not_available");
  await notifyClassroomMembers(
    context,
    classroom,
    appUid,
    `تكليف جديد في ${boundedString(classroom.name, 120)}`,
    `${actor.name}: ${title.slice(0, 140)}`,
    actor.name,
  );
  return { assignment: inserted.data };
}

/// Loads an assignment and the actor's standing in its class.
async function requireClassroomAssignment(
  context: ServiceContext,
  appUid: string,
  assignmentId: string,
): Promise<{
  assignment: Record<string, unknown>;
  classroom: ClassroomRow;
  role: string;
}> {
  if (!assignmentId) throw new Error("validation");
  const found = await context.client.from("classroom_assignments")
    .select("id, class_id, title, max_points, due_date")
    .eq("id", assignmentId).maybeSingle();
  if (found.error) throw new Error("not_available");
  if (!found.data) throw new Error("not_found");
  const assignment = found.data as Record<string, unknown>;
  const { classroom, role } = await requireClassroomMember(
    context,
    appUid,
    boundedString(assignment.class_id, 200),
  );
  return { assignment, classroom, role };
}

async function upsertClassroomSubmission(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const assignmentId = boundedString(body.assignment_id, 200);
  const content = typeof body.content === "string"
    ? body.content.trim().slice(0, 10000)
    : "";
  if (!content) throw new Error("validation");
  await parityRateLimit(context, appUid, "classroom_submission_upsert", 30, 3600);
  const { role } = await requireClassroomAssignment(
    context,
    appUid,
    assignmentId,
  );
  // Students hand work in; the teacher grades it (the web's split).
  if (role === "creator") throw new Error("classroom_forbidden");
  const actor = await classroomActorProfile(context, appUid);
  const existing = await context.client.from("classroom_submissions")
    .select("id").eq("assignment_id", assignmentId).eq("student_id", appUid)
    .maybeSingle();
  if (existing.error) throw new Error("not_available");
  const columns =
    "id, assignment_id, student_id, student_name, content, submitted_at, grade, feedback, graded_at";
  // Resubmitting replaces the answer and keeps any grade/feedback,
  // exactly like the web's upsert payload (which carries neither).
  const saved = existing.data
    ? await context.client.from("classroom_submissions")
      .update({
        content,
        student_name: actor.name,
        submitted_at: new Date().toISOString(),
      })
      .eq("id", boundedString(existing.data.id, 200))
      .eq("student_id", appUid).select(columns).single()
    : await context.client.from("classroom_submissions").insert({
      id: crypto.randomUUID(),
      assignment_id: assignmentId,
      student_id: appUid,
      student_name: actor.name,
      content,
      submitted_at: new Date().toISOString(),
    }).select(columns).single();
  if (saved.error || !saved.data) throw new Error("not_available");
  return { submission: saved.data };
}

async function gradeClassroomSubmission(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const submissionId = boundedString(body.submission_id, 200);
  const feedback = boundedString(body.feedback, 2000);
  if (!submissionId || typeof body.grade !== "number" ||
    !Number.isFinite(body.grade)) {
    throw new Error("validation");
  }
  const grade = Math.round(body.grade);
  await parityRateLimit(context, appUid, "classroom_submission_grade", 120, 3600);
  const found = await context.client.from("classroom_submissions")
    .select("id, assignment_id, student_id").eq("id", submissionId)
    .maybeSingle();
  if (found.error) throw new Error("not_available");
  if (!found.data) throw new Error("not_found");
  const { assignment, role } = await requireClassroomAssignment(
    context,
    appUid,
    boundedString(found.data.assignment_id, 200),
  );
  if (role !== "creator") throw new Error("classroom_forbidden");
  const maxPoints = Math.round(classroomNumber(assignment.max_points)) || 100;
  if (grade < 0 || grade > maxPoints) throw new Error("validation");
  const updated = await context.client.from("classroom_submissions")
    .update({
      grade,
      feedback: feedback || null,
      graded_at: new Date().toISOString(),
    })
    .eq("id", submissionId)
    .select("id, assignment_id, student_id, student_name, content, submitted_at, grade, feedback, graded_at")
    .single();
  if (updated.error || !updated.data) throw new Error("not_available");
  return { submission: updated.data };
}

async function loadClassroomFiles(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  await parityRateLimit(context, appUid, "classroom_files", 120, 60);
  await requireClassroomMember(context, appUid, classId);
  const result = await context.client.from("classroom_shared_files")
    .select("id, class_id, name, shared_by, shared_by_name, size_bytes, file_type, url, shared_at")
    .eq("class_id", classId).order("shared_at", { ascending: false })
    .limit(200);
  if (result.error) throw new Error("not_available");
  return {
    files: ((result.data ?? []) as Record<string, unknown>[]).map((row) => ({
      ...row,
      is_mine: boundedString(row.shared_by, MAX_UID_LENGTH) === appUid,
    })),
  };
}

async function addClassroomFile(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  const name = boundedString(body.name, 200);
  const fileType = boundedString(body.file_type, 20);
  const sizeBytes = Math.max(0, Math.round(classroomNumber(body.size_bytes)));
  const url = body.url === undefined || body.url === null || body.url === ""
    ? ""
    : classroomHttpUrl(body.url);
  if (
    !name || !CLASSROOM_FILE_TYPES.has(fileType) ||
    sizeBytes > 512 * 1024 * 1024 ||
    (body.url && !url) || (fileType === "link" && !url)
  ) {
    throw new Error("validation");
  }
  await parityRateLimit(context, appUid, "classroom_file_add", 30, 3600);
  const { classroom, role } = await requireClassroomMember(
    context,
    appUid,
    classId,
  );
  const canShare = role === "creator" || role === "co-moderator" ||
    classroom.allow_student_media !== false;
  if (!canShare) throw new Error("classroom_media_closed");
  const actor = await classroomActorProfile(context, appUid);
  const inserted = await context.client.from("classroom_shared_files").insert({
    id: crypto.randomUUID(),
    class_id: classId,
    name,
    shared_by: appUid,
    shared_by_name: actor.name,
    size_bytes: sizeBytes || null,
    file_type: fileType,
    url: url || null,
  }).select("id, class_id, name, shared_by, shared_by_name, size_bytes, file_type, url, shared_at").single();
  if (inserted.error || !inserted.data) throw new Error("not_available");
  await notifyClassroomMembers(
    context,
    classroom,
    appUid,
    `ملف جديد في ${boundedString(classroom.name, 120)}`,
    `${actor.name} أضاف الملف: ${name}`,
    actor.name,
  );
  return { file: { ...inserted.data, is_mine: true } };
}

/// The table's own delete policy (sharer or class creator), which the
/// web UI never surfaced; a registry with no way to remove a mistake
/// would trap the class, so the phone offers it to exactly those two.
async function deleteClassroomFile(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const fileId = boundedString(body.file_id, 200);
  if (!fileId) throw new Error("validation");
  await parityRateLimit(context, appUid, "classroom_file_delete", 30, 3600);
  const found = await context.client.from("classroom_shared_files")
    .select("id, class_id, shared_by").eq("id", fileId).maybeSingle();
  if (found.error) throw new Error("not_available");
  if (!found.data) throw new Error("not_found");
  const { role } = await requireClassroomMember(
    context,
    appUid,
    boundedString(found.data.class_id, 200),
  );
  if (
    role !== "creator" &&
    boundedString(found.data.shared_by, MAX_UID_LENGTH) !== appUid
  ) {
    throw new Error("classroom_forbidden");
  }
  const removed = await context.client.from("classroom_shared_files")
    .delete().eq("id", fileId).select("id");
  if (removed.error) throw new Error("not_available");
  if ((removed.data?.length ?? 0) === 0) throw new Error("not_found");
  return { deleted: true };
}

async function loadClassroomAttendance(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  const date = classroomDate(body.date) ||
    new Date().toISOString().slice(0, 10);
  await parityRateLimit(context, appUid, "classroom_attendance", 120, 60);
  const { role } = await requireClassroomMember(context, appUid, classId);
  const columns =
    "id, class_id, student_id, attendance_date, status, note, marked_at";
  let dayQuery = context.client.from("classroom_attendance_records")
    .select(columns).eq("class_id", classId).eq("attendance_date", date)
    .order("student_id", { ascending: true }).limit(500);
  if (role !== "creator") dayQuery = dayQuery.eq("student_id", appUid);
  // Month summary over the same scope the day view uses.
  const monthStart = `${date.slice(0, 8)}01`;
  const monthEndDate = new Date(`${monthStart}T00:00:00Z`);
  monthEndDate.setUTCMonth(monthEndDate.getUTCMonth() + 1);
  const monthEnd = monthEndDate.toISOString().slice(0, 10);
  let monthQuery = context.client.from("classroom_attendance_records")
    .select("student_id, status").eq("class_id", classId)
    .gte("attendance_date", monthStart).lt("attendance_date", monthEnd)
    .limit(5000);
  if (role !== "creator") monthQuery = monthQuery.eq("student_id", appUid);
  const [day, month] = await Promise.all([dayQuery, monthQuery]);
  if (day.error || month.error) throw new Error("not_available");
  const summary: Record<string, number> = {
    present: 0,
    late: 0,
    absent: 0,
    excused: 0,
  };
  for (const row of (month.data ?? []) as Record<string, unknown>[]) {
    const status = boundedString(row.status, 20);
    if (status in summary) summary[status] += 1;
  }
  return {
    date,
    records: day.data ?? [],
    month_summary: summary,
    month_records: (month.data ?? []).length,
  };
}

async function markClassroomAttendance(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  const studentId = boundedString(body.student_id, MAX_UID_LENGTH);
  const date = classroomDate(body.date);
  const status = boundedString(body.status, 20).toLowerCase();
  const note = boundedString(body.note, 280);
  if (!studentId || !date || !CLASSROOM_ATTENDANCE_STATUSES.has(status)) {
    throw new Error("validation");
  }
  await parityRateLimit(context, appUid, "classroom_attendance_mark", 240, 3600);
  await requireClassroomCreator(context, appUid, classId);
  const enrolled = await context.client.from("classroom_students")
    .select("id").eq("class_id", classId).eq("student_id", studentId)
    .maybeSingle();
  if (enrolled.error) throw new Error("not_available");
  if (!enrolled.data) throw new Error("not_found");
  // The web RPC's own upsert, scoped here: creator checked above,
  // enrolment checked above, marked_by forced to the actor.
  const saved = await context.client.from("classroom_attendance_records")
    .upsert({
      class_id: classId,
      student_id: studentId,
      attendance_date: date,
      status,
      marked_by: appUid,
      marked_at: new Date().toISOString(),
      note: note || null,
      updated_at: new Date().toISOString(),
    }, { onConflict: "class_id,student_id,attendance_date" })
    .select("id, class_id, student_id, attendance_date, status, note, marked_at")
    .single();
  if (saved.error || !saved.data) throw new Error("not_available");
  return { record: saved.data };
}

async function loadClassroomLessons(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  await parityRateLimit(context, appUid, "classroom_lessons", 120, 60);
  await requireClassroomMember(context, appUid, classId);
  const result = await context.client.from("classroom_lesson_videos")
    .select("id, class_id, creator_id, creator_name, title, description, video_url, video_type, is_live, is_pinned, view_count, created_at")
    .eq("class_id", classId).order("created_at", { ascending: false })
    .limit(200);
  if (result.error) throw new Error("not_available");
  return { lessons: result.data ?? [] };
}

async function addClassroomLesson(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  const title = boundedString(body.title, 200);
  const description = boundedString(body.description, 1000);
  const rawUrl = boundedString(body.video_url, 1000);
  const isLive = body.is_live === true;
  // The web accepts a YouTube URL/id, or any http(s) link for a live
  // stream; anything else is refused before it is stored.
  const youtubeId =
    /(?:youtube\.com\/(?:watch\?v=|embed\/|shorts\/|live\/)|youtu\.be\/)([A-Za-z0-9_-]{11})/.test(rawUrl) ||
    /^[A-Za-z0-9_-]{11}$/.test(rawUrl);
  const videoUrl = youtubeId ? rawUrl : classroomHttpUrl(rawUrl);
  if (!title || !videoUrl) throw new Error("validation");
  await parityRateLimit(context, appUid, "classroom_lesson_add", 20, 86400);
  await requireClassroomCreator(context, appUid, classId);
  const actor = await classroomActorProfile(context, appUid);
  const inserted = await context.client.from("classroom_lesson_videos").insert({
    id: `lv-${crypto.randomUUID()}`,
    class_id: classId,
    creator_id: appUid,
    creator_name: actor.name,
    title,
    description: description || null,
    video_url: videoUrl,
    video_type: isLive ? "live" : "youtube",
    is_live: isLive,
  }).select("id, class_id, creator_id, creator_name, title, description, video_url, video_type, is_live, is_pinned, view_count, created_at").single();
  if (inserted.error || !inserted.data) throw new Error("not_available");
  return { lesson: inserted.data };
}

async function requireClassroomLesson(
  context: ServiceContext,
  appUid: string,
  lessonId: string,
): Promise<{ lesson: Record<string, unknown>; role: string }> {
  if (!lessonId) throw new Error("validation");
  const found = await context.client.from("classroom_lesson_videos")
    .select("id, class_id, view_count").eq("id", lessonId).maybeSingle();
  if (found.error) throw new Error("not_available");
  if (!found.data) throw new Error("not_found");
  const { role } = await requireClassroomMember(
    context,
    appUid,
    boundedString(found.data.class_id, 200),
  );
  return { lesson: found.data as Record<string, unknown>, role };
}

async function deleteClassroomLesson(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const lessonId = boundedString(body.lesson_id, 200);
  await parityRateLimit(context, appUid, "classroom_lesson_delete", 30, 3600);
  const { lesson, role } = await requireClassroomLesson(
    context,
    appUid,
    lessonId,
  );
  if (role !== "creator") throw new Error("classroom_forbidden");
  const removed = await context.client.from("classroom_lesson_videos")
    .delete().eq("id", lessonId)
    .eq("class_id", boundedString(lesson.class_id, 200)).select("id");
  if (removed.error) throw new Error("not_available");
  if ((removed.data?.length ?? 0) === 0) throw new Error("not_found");
  return { deleted: true };
}

async function viewClassroomLesson(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const lessonId = boundedString(body.lesson_id, 200);
  await parityRateLimit(context, appUid, "classroom_lesson_view", 120, 3600);
  const { lesson } = await requireClassroomLesson(context, appUid, lessonId);
  const rpc = await context.client.rpc("increment_lesson_video_views", {
    p_video_id: lessonId,
  });
  if (!rpc.error) {
    return { view_count: classroomNumber(lesson.view_count) + 1 };
  }
  const next = classroomNumber(lesson.view_count) + 1;
  const updated = await context.client.from("classroom_lesson_videos")
    .update({ view_count: next }).eq("id", lessonId)
    .select("view_count").single();
  if (updated.error || !updated.data) throw new Error("not_available");
  return { view_count: classroomNumber(updated.data.view_count) };
}

async function loadClassroomChallenges(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  await parityRateLimit(context, appUid, "classroom_challenges", 120, 60);
  await requireClassroomMember(context, appUid, classId);
  // get_learning_class_challenges, replicated over its tables: the
  // last week's challenges, my contribution count, my claim flag —
  // never a peer's score or rank.
  const since = new Date(Date.now() - 7 * 24 * 3600 * 1000).toISOString();
  const challenges = await context.client.from("learning_class_challenges")
    .select("id, title, description, target_count, current_count, ends_at, completed_at, reward_points")
    .eq("class_id", classId).gte("ends_at", since)
    .order("ends_at", { ascending: true }).limit(50);
  if (challenges.error) throw new Error("not_available");
  const rows = (challenges.data ?? []) as Record<string, unknown>[];
  const ids = rows.map((row) => boundedString(row.id, 64));
  const contributions = new Map<string, number>();
  const claimed = new Set<string>();
  if (ids.length > 0) {
    const [mine, claims] = await Promise.all([
      context.client.from("learning_class_challenge_contributions")
        .select("challenge_id").in("challenge_id", ids)
        .eq("user_id", appUid).limit(5000),
      context.client.from("learning_class_challenge_claims")
        .select("challenge_id").in("challenge_id", ids)
        .eq("user_id", appUid).limit(50),
    ]);
    if (mine.error || claims.error) throw new Error("not_available");
    for (const row of (mine.data ?? []) as Record<string, unknown>[]) {
      const id = boundedString(row.challenge_id, 64);
      contributions.set(id, (contributions.get(id) ?? 0) + 1);
    }
    for (const row of (claims.data ?? []) as Record<string, unknown>[]) {
      claimed.add(boundedString(row.challenge_id, 64));
    }
  }
  return {
    challenges: rows.map((row) => ({
      ...row,
      my_contributions: contributions.get(boundedString(row.id, 64)) ?? 0,
      claimed: claimed.has(boundedString(row.id, 64)),
    })),
  };
}

async function createClassroomChallenge(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  const title = boundedString(body.title, 80);
  const description = boundedString(body.description, 280);
  const target = Math.round(classroomNumber(body.target_count));
  const endsAtText = boundedString(body.ends_at, 64);
  const endsAt = Date.parse(endsAtText);
  const now = Date.now();
  // The web RPC's own validation, unchanged.
  if (
    title.length < 3 || target < 3 || target > 500 ||
    Number.isNaN(endsAt) || endsAt <= now + 3600 * 1000 ||
    endsAt > now + 31 * 24 * 3600 * 1000
  ) {
    throw new Error("validation");
  }
  await parityRateLimit(context, appUid, "classroom_challenge_create", 10, 86400);
  await requireClassroomCreator(context, appUid, classId);
  const inserted = await context.client.from("learning_class_challenges")
    .insert({
      class_id: classId,
      title,
      description,
      target_count: target,
      ends_at: new Date(endsAt).toISOString(),
      created_by: appUid,
    })
    .select("id, title, description, target_count, current_count, ends_at, completed_at, reward_points")
    .single();
  if (inserted.error || !inserted.data) throw new Error("not_available");
  return {
    challenge: { ...inserted.data, my_contributions: 0, claimed: false },
  };
}

/// True when PostgREST cannot find the *_for twin — the challenges /
/// season migration has not been applied to this database yet.
function classroomRpcMissing(error: unknown): boolean {
  const message = error && typeof error === "object" &&
      "message" in error
    ? String((error as Record<string, unknown>).message ?? "")
    : "";
  return /could not find the function|schema cache|does not exist/i.test(
    message,
  );
}

async function claimClassroomChallenge(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const challengeId = boundedString(body.challenge_id, 64);
  if (!CLASSROOM_UUID_PATTERN.test(challengeId)) {
    throw new Error("validation");
  }
  await parityRateLimit(context, appUid, "classroom_challenge_claim", 30, 3600);
  // Membership is checked again inside the twin; this lookup only
  // keeps a stranger's claim from reaching the payout function.
  const found = await context.client.from("learning_class_challenges")
    .select("id, class_id, completed_at").eq("id", challengeId).maybeSingle();
  if (found.error) throw new Error("not_available");
  if (!found.data) throw new Error("not_found");
  await requireClassroomMember(
    context,
    appUid,
    boundedString(found.data.class_id, 200),
  );
  if (!found.data.completed_at) throw new Error("challenge_incomplete");
  const rpc = await context.client.rpc(
    "claim_learning_class_challenge_for",
    { p_actor_uid: appUid, p_challenge_id: challengeId },
  );
  if (rpc.error) {
    if (classroomRpcMissing(rpc.error)) throw new Error("not_available");
    throw new Error("conflict");
  }
  const result = (rpc.data ?? {}) as Record<string, unknown>;
  if (result.claimed !== true) throw new Error("already_claimed");
  return { claimed: true, points: classroomNumber(result.points) };
}

async function loadActiveSeason(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "season_active", 120, 60);
  const nowIso = new Date().toISOString();
  const seasons = await context.client.from("seasons")
    .select("id, name, name_ar, description, description_ar, start_date, end_date")
    .eq("is_active", true).eq("is_archived", false)
    .lte("start_date", nowIso).gte("end_date", nowIso)
    .order("end_date", { ascending: true }).limit(5);
  if (seasons.error) throw new Error("not_available");
  for (const season of (seasons.data ?? []) as Record<string, unknown>[]) {
    const seasonId = boundedString(season.id, 200);
    const choices = await context.client
      .from("learning_season_reward_choices")
      .select("choice_key, reward_type, reward_amount, reward_badge_id, required_quizzes")
      .eq("season_id", seasonId).eq("is_active", true)
      .order("choice_key", { ascending: true }).limit(20);
    if (choices.error) throw new Error("not_available");
    const choiceRows = (choices.data ?? []) as Record<string, unknown>[];
    if (choiceRows.length === 0) continue;
    const [completed, claim] = await Promise.all([
      context.client.from("completions")
        .select("id", { count: "exact", head: true })
        .eq("taker_id", appUid)
        .gte("created_at", boundedString(season.start_date, 64))
        .lte("created_at", boundedString(season.end_date, 64)),
      context.client.from("learning_season_reward_claims")
        .select("choice_key").eq("season_id", seasonId)
        .eq("user_id", appUid).maybeSingle(),
    ]);
    if (completed.error || claim.error) throw new Error("not_available");
    return {
      season: {
        id: seasonId,
        name: season.name ?? "",
        name_ar: season.name_ar ?? null,
        description: season.description ?? null,
        description_ar: season.description_ar ?? null,
        ends_at: season.end_date ?? null,
      },
      completed_quizzes: completed.count ?? 0,
      choices: choiceRows.map((choice) => ({
        key: choice.choice_key,
        type: choice.reward_type,
        amount: classroomNumber(choice.reward_amount),
        badge_id: choice.reward_badge_id ?? null,
        required_quizzes: classroomNumber(choice.required_quizzes),
      })),
      claimed_choice: claim.data
        ? boundedString(claim.data.choice_key, 64)
        : null,
    };
  }
  return { season: null, completed_quizzes: 0, choices: [], claimed_choice: null };
}

async function claimSeasonReward(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const seasonId = boundedString(body.season_id, 200);
  const choiceKey = boundedString(body.choice_key, 64);
  if (!seasonId || !/^[a-z0-9_]{3,40}$/.test(choiceKey)) {
    throw new Error("validation");
  }
  await parityRateLimit(context, appUid, "season_claim", 30, 3600);
  const rpc = await context.client.rpc("claim_learning_season_reward_for", {
    p_actor_uid: appUid,
    p_season_id: seasonId,
    p_choice_key: choiceKey,
  });
  if (rpc.error) {
    if (classroomRpcMissing(rpc.error)) throw new Error("not_available");
    const message = String(
      (rpc.error as Record<string, unknown>).message ?? "",
    );
    if (/not active/i.test(message)) throw new Error("season_inactive");
    if (/requirement/i.test(message)) throw new Error("season_requirement");
    if (/higher membership plan/i.test(message)) {
      throw new Error("plan_required");
    }
    if (/too_many_pending_orders/i.test(message)) {
      throw new Error("too_many_pending");
    }
    if (/not found/i.test(message)) throw new Error("not_found");
    throw new Error("conflict");
  }
  const result = (rpc.data ?? {}) as Record<string, unknown>;
  if (result.claimed !== true) throw new Error("already_claimed");
  return { claimed: true, choice: choiceKey };
}

/// Gradebook read model. The teacher gets every student's row (the web
/// table); a student gets their own row plus the class average — the
/// web leaked peers' assignment points through a client-side sum over
/// rows RLS never gave it, and the phone does not repeat that.
async function loadClassroomGrades(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  await parityRateLimit(context, appUid, "classroom_grades", 120, 60);
  const { role } = await requireClassroomMember(context, appUid, classId);
  const [students, assignments] = await Promise.all([
    classroomStudentRows(context, classId),
    context.client.from("classroom_assignments")
      .select("id, title, max_points, due_date").eq("class_id", classId)
      .order("created_at", { ascending: false }).limit(200),
  ]);
  if (assignments.error) throw new Error("not_available");
  const assignmentRows = (assignments.data ?? []) as Record<string, unknown>[];
  const maxByAssignment = new Map(
    assignmentRows.map((row) => [
      boundedString(row.id, 200),
      classroomNumber(row.max_points) || 100,
    ]),
  );
  let submissions: Record<string, unknown>[] = [];
  if (assignmentRows.length > 0) {
    let query = context.client.from("classroom_submissions")
      .select("assignment_id, student_id, grade, feedback, submitted_at")
      .in("assignment_id", [...maxByAssignment.keys()])
      .order("submitted_at", { ascending: false }).limit(2000);
    if (role !== "creator") query = query.eq("student_id", appUid);
    const result = await query;
    if (result.error) throw new Error("not_available");
    submissions = (result.data ?? []) as Record<string, unknown>[];
  }
  const gradedFor = (studentId: string) =>
    submissions.filter((row) =>
      boundedString(row.student_id, MAX_UID_LENGTH) === studentId &&
      row.grade !== null && row.grade !== undefined
    );
  const rowFor = (student: Record<string, unknown>) => {
    const studentId = boundedString(student.student_id, MAX_UID_LENGTH);
    const graded = gradedFor(studentId);
    return {
      student_id: studentId,
      student_name: boundedString(student.student_name, MAX_NAME_LENGTH) ||
        "طالب",
      avg_score: classroomNumber(student.avg_score),
      completed_quizzes: classroomNumber(student.completed_quizzes),
      assignment_points: graded.reduce(
        (sum, row) => sum + classroomNumber(row.grade),
        0,
      ),
      assignment_max: graded.reduce(
        (sum, row) =>
          sum + (maxByAssignment.get(boundedString(row.assignment_id, 200)) ??
            100),
        0,
      ),
      graded_count: graded.length,
      is_me: studentId === appUid,
    };
  };
  const scored = students.filter((student) =>
    classroomNumber(student.avg_score) > 0
  );
  const classAvg = scored.length === 0
    ? null
    : scored.reduce(
      (sum, student) => sum + classroomNumber(student.avg_score),
      0,
    ) / scored.length;
  const visible = role === "creator"
    ? students
    : students.filter((student) =>
      boundedString(student.student_id, MAX_UID_LENGTH) === appUid
    );
  // My per-assignment detail, for the student view (and the teacher's
  // own row never needs it).
  const titleByAssignment = new Map(
    assignmentRows.map((row) => [
      boundedString(row.id, 200),
      boundedString(row.title, 200),
    ]),
  );
  const myDetail = submissions
    .filter((row) => boundedString(row.student_id, MAX_UID_LENGTH) === appUid)
    .map((row) => ({
      assignment_id: boundedString(row.assignment_id, 200),
      title: titleByAssignment.get(boundedString(row.assignment_id, 200)) ??
        "",
      grade: row.grade === null || row.grade === undefined
        ? null
        : classroomNumber(row.grade),
      max_points:
        maxByAssignment.get(boundedString(row.assignment_id, 200)) ?? 100,
      feedback: boundedString(row.feedback, 2000),
      submitted_at: row.submitted_at ?? null,
    }));
  return {
    rows: visible.map(rowFor),
    class_avg_score: classAvg,
    my_detail: myDetail,
    assignment_count: assignmentRows.length,
  };
}

/// Calendar read model: real deadlines only — assignment due dates,
/// lesson dates, challenge ends. The web's grid was a mockup.
async function loadClassroomCalendar(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  await parityRateLimit(context, appUid, "classroom_calendar", 120, 60);
  await requireClassroomMember(context, appUid, classId);
  const [assignments, lessons, challenges] = await Promise.all([
    context.client.from("classroom_assignments")
      .select("id, title, due_date, max_points").eq("class_id", classId)
      .order("due_date", { ascending: true }).limit(200),
    context.client.from("classroom_lesson_videos")
      .select("id, title, is_live, created_at").eq("class_id", classId)
      .order("created_at", { ascending: false }).limit(200),
    context.client.from("learning_class_challenges")
      .select("id, title, ends_at, completed_at").eq("class_id", classId)
      .order("ends_at", { ascending: true }).limit(50),
  ]);
  if (assignments.error || lessons.error || challenges.error) {
    throw new Error("not_available");
  }
  const events: Record<string, unknown>[] = [];
  for (const row of (assignments.data ?? []) as Record<string, unknown>[]) {
    const date = classroomDate(row.due_date);
    if (!date) continue;
    events.push({
      id: boundedString(row.id, 200),
      kind: "assignment",
      title: boundedString(row.title, 200),
      date,
      detail: `الدرجة العظمى ${classroomNumber(row.max_points) || 100}`,
    });
  }
  for (const row of (lessons.data ?? []) as Record<string, unknown>[]) {
    const created = boundedString(row.created_at, 64);
    const date = classroomDate(created.slice(0, 10));
    if (!date) continue;
    events.push({
      id: boundedString(row.id, 200),
      kind: "lesson",
      title: boundedString(row.title, 200),
      date,
      detail: row.is_live === true ? "بث مباشر" : "حصة مسجلة",
    });
  }
  for (const row of (challenges.data ?? []) as Record<string, unknown>[]) {
    const ends = boundedString(row.ends_at, 64);
    const date = classroomDate(ends.slice(0, 10));
    if (!date) continue;
    events.push({
      id: boundedString(row.id, 64),
      kind: "challenge",
      title: boundedString(row.title, 200),
      date,
      detail: row.completed_at ? "اكتمل التحدي" : "نهاية التحدي",
    });
  }
  events.sort((a, b) =>
    boundedString(a.date, 10).localeCompare(boundedString(b.date, 10))
  );
  return { events };
}

/// Analytics read model over the class's real rows. Peer-level detail
/// (top students) is the teacher's; a student sees class aggregates
/// and their own standing against them.
async function loadClassroomAnalytics(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const classId = boundedString(body.class_id, 200);
  await parityRateLimit(context, appUid, "classroom_analytics", 60, 60);
  const { role } = await requireClassroomMember(context, appUid, classId);
  const [students, quizzes, assignments] = await Promise.all([
    classroomStudentRows(context, classId),
    classroomQuizRows(context, classId),
    context.client.from("classroom_assignments")
      .select("id, max_points").eq("class_id", classId).limit(200),
  ]);
  if (assignments.error) throw new Error("not_available");
  const quizIds = quizzes.map((quiz) => boundedString(quiz.id, 200));
  const completions = await classroomCompletions(context, quizIds);
  const percent = (row: Record<string, unknown>) => {
    const total = classroomNumber(row.total_questions);
    return total > 0 ? (classroomNumber(row.score) / total) * 100 : null;
  };
  const percents = completions
    .map(percent)
    .filter((value): value is number => value !== null);
  const avgPercent = percents.length === 0
    ? null
    : percents.reduce((sum, value) => sum + value, 0) / percents.length;
  const buckets = [0, 0, 0, 0];
  for (const value of percents) {
    if (value < 50) buckets[0] += 1;
    else if (value < 70) buckets[1] += 1;
    else if (value < 85) buckets[2] += 1;
    else buckets[3] += 1;
  }
  // Completions per week, the last eight weeks oldest first.
  const weekMs = 7 * 24 * 3600 * 1000;
  const now = Date.now();
  const weekly = Array.from({ length: 8 }, () => 0);
  for (const row of completions) {
    const at = Date.parse(boundedString(row.created_at, 64));
    if (Number.isNaN(at)) continue;
    const weeksAgo = Math.floor((now - at) / weekMs);
    if (weeksAgo >= 0 && weeksAgo < 8) weekly[7 - weeksAgo] += 1;
  }
  const perQuiz = quizzes.map((quiz) => {
    const quizId = boundedString(quiz.id, 200);
    const rows = completions.filter((row) =>
      boundedString(row.quiz_id, 200) === quizId
    );
    const values = rows.map(percent).filter(
      (value): value is number => value !== null,
    );
    return {
      quiz_id: quizId,
      title: boundedString(quiz.title, 200),
      solved: new Set(
        rows.map((row) => boundedString(row.taker_id, MAX_UID_LENGTH)),
      ).size,
      attempts: rows.length,
      avg_percent: values.length === 0
        ? null
        : values.reduce((sum, value) => sum + value, 0) / values.length,
    };
  });
  const assignmentRows = (assignments.data ?? []) as Record<string, unknown>[];
  let submissionStats = { submitted: 0, graded: 0, avg_grade_percent: null as number | null };
  if (assignmentRows.length > 0) {
    const maxByAssignment = new Map(
      assignmentRows.map((row) => [
        boundedString(row.id, 200),
        classroomNumber(row.max_points) || 100,
      ]),
    );
    const result = await context.client.from("classroom_submissions")
      .select("assignment_id, grade")
      .in("assignment_id", [...maxByAssignment.keys()]).limit(2000);
    if (result.error) throw new Error("not_available");
    const rows = (result.data ?? []) as Record<string, unknown>[];
    const graded = rows.filter((row) =>
      row.grade !== null && row.grade !== undefined
    );
    submissionStats = {
      submitted: rows.length,
      graded: graded.length,
      avg_grade_percent: graded.length === 0
        ? null
        : graded.reduce(
          (sum, row) =>
            sum +
            (classroomNumber(row.grade) /
              (maxByAssignment.get(boundedString(row.assignment_id, 200)) ??
                100)) * 100,
          0,
        ) / graded.length,
    };
  }
  const since30 = new Date(now - 30 * 24 * 3600 * 1000)
    .toISOString().slice(0, 10);
  let attendanceQuery = context.client
    .from("classroom_attendance_records")
    .select("status").eq("class_id", classId)
    .gte("attendance_date", since30).limit(5000);
  if (role !== "creator") {
    attendanceQuery = attendanceQuery.eq("student_id", appUid);
  }
  const attendance = await attendanceQuery;
  if (attendance.error) throw new Error("not_available");
  const attendanceCounts: Record<string, number> = {
    present: 0,
    late: 0,
    absent: 0,
    excused: 0,
  };
  for (const row of (attendance.data ?? []) as Record<string, unknown>[]) {
    const status = boundedString(row.status, 20);
    if (status in attendanceCounts) attendanceCounts[status] += 1;
  }
  const myPercents = completions
    .filter((row) => boundedString(row.taker_id, MAX_UID_LENGTH) === appUid)
    .map(percent)
    .filter((value): value is number => value !== null);
  return {
    member_count: students.length + 1,
    student_count: students.length,
    quiz_count: quizzes.length,
    completion_count: completions.length,
    avg_percent: avgPercent,
    my_avg_percent: myPercents.length === 0
      ? null
      : myPercents.reduce((sum, value) => sum + value, 0) / myPercents.length,
    my_completion_count: myPercents.length,
    pass_percent: percents.length === 0
      ? null
      : (percents.filter((value) => value >= 50).length / percents.length) *
        100,
    score_buckets: buckets,
    weekly_completions: weekly,
    per_quiz: perQuiz,
    assignment_count: assignmentRows.length,
    submissions: submissionStats,
    attendance_30d: attendanceCounts,
    top_students: role === "creator"
      ? [...students]
        .filter((student) => classroomNumber(student.avg_score) > 0)
        .sort((a, b) =>
          classroomNumber(b.avg_score) - classroomNumber(a.avg_score)
        )
        .slice(0, 5)
        .map((student) => ({
          student_name:
            boundedString(student.student_name, MAX_NAME_LENGTH) || "طالب",
          avg_score: classroomNumber(student.avg_score),
          completed_quizzes: classroomNumber(student.completed_quizzes),
        }))
      : [],
  };
}


/// ---------------------------------------------------------------------------
/// Parity Pack 1 — billing / membership / coupons / store cash orders.
///
/// Manual payment, exactly as the web: transfer to a destination the
/// database serves (never one typed into the app), receipt screenshot as a
/// base64 data-URL in premium_requests.payment_screenshot (the admin UI
/// renders that column as an image src), admin approval on the web. Prices,
/// discounts, amounts and statuses are derived here from subscription_plans
/// + coupon_codes; the client sends a plan id, a method, an optional coupon
/// code and the receipt — never a price, never a status. A 100% coupon
/// activates through redeem_coupon_for_user_for and leaves the same
/// PROMO_100_FREE sentinel row the web leaves; a trial leaves the
/// TRIAL_OFFER_<days>_DAYS sentinel so eligibility/expiry triggers and the
/// admin queue work unchanged. Until the billing migration lands, the two
/// RPC-backed writes answer not_available and the app says so with the web
/// door beside it; catalog/validate/history reads work from the tables.
/// ---------------------------------------------------------------------------

const BILLING_RECEIPT_MAX_CHARS = 2_800_000; // ~2 MB decoded, web compresses first
const STORE_RECEIPT_MAX_CHARS = 1_450_000; // reward_store_orders check is 1.5M
const RECEIPT_DATA_URL = /^data:image\/(jpeg|png|webp);base64,[A-Za-z0-9+/=]+$/;
const CLIENT_REQUEST_ID = /^[A-Za-z0-9_-]{8,80}$/;

function billingNumber(value: unknown): number {
  const parsed = typeof value === "number" ? value : Number(value);
  return Number.isFinite(parsed) ? parsed : 0;
}

function moneyRound(value: number): number {
  return Math.round(value * 100) / 100;
}

/// The member's own row, for name/email on the request and membership
/// derivation. Scoped by the resolved uid; never a uid from the body.
async function billingUserRow(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown> | null> {
  const result = await context.client
    .from("users")
    .select("uid, name, email, is_premium, is_lifetime, is_founder, renewal_date, plan_id, plan_name")
    .eq("uid", appUid)
    .maybeSingle();
  if (result.error || !result.data) return null;
  return result.data as Record<string, unknown>;
}

/// Membership exactly as get_my_membership_status derives it. The *_for RPC
/// is preferred once the migration lands; the table derivation is the same
/// rule (effective_membership_active) so the screen is honest before that.
async function loadMembership(
  context: ServiceContext,
  appUid: string,
  userRow?: Record<string, unknown> | null,
): Promise<Record<string, unknown> | null> {
  const rpc = await context.client.rpc("get_my_membership_status_for", {
    p_actor_uid: appUid,
  });
  if (!rpc.error) {
    const row = asRows(rpc.data)[0];
    if (row) return row;
  }
  const user = userRow ?? await billingUserRow(context, appUid);
  if (!user) return null;
  const renewal = boundedString(user.renewal_date, 64) || null;
  const renewalMs = renewal ? Date.parse(renewal) : Number.NaN;
  const active = user.is_premium === true &&
    (user.is_lifetime === true || user.is_founder === true ||
      renewal === null || (Number.isFinite(renewalMs) && renewalMs > Date.now()));
  return {
    is_premium: active,
    plan_id: boundedString(user.plan_id, 64) || null,
    plan_name: active ? boundedString(user.plan_name, 120) || null : "Free",
    is_lifetime: user.is_lifetime === true,
    is_founder: user.is_founder === true,
    renewal_date: renewal,
    membership_status: user.is_premium !== true ? "free" : active ? "active" : "expired",
    is_expired: user.is_premium === true && !active,
  };
}

/// Trial eligibility, mirroring user_has_live_paid_plan / user_has_used_trial
/// (20261204120000). The insert guard trigger re-checks server-side; this
/// read only decides what the screen offers.
async function trialEligibility(
  context: ServiceContext,
  appUid: string,
  user: Record<string, unknown> | null,
): Promise<{ eligible: boolean; reason: string | null }> {
  if (!user) return { eligible: false, reason: "unknown" };
  const renewal = boundedString(user.renewal_date, 64);
  const renewalMs = renewal ? Date.parse(renewal) : Number.NaN;
  const livePaid = (user.is_lifetime === true || user.is_founder === true ||
      (user.is_premium === true &&
        (renewal === "" || (Number.isFinite(renewalMs) && renewalMs > Date.now())))) &&
    !/تجريب|trial/i.test(boundedString(user.plan_name, 120)) &&
    !/trial/i.test(boundedString(user.plan_id, 64));
  if (livePaid) return { eligible: false, reason: "paid_active" };
  if (/^trial_/i.test(boundedString(user.plan_id, 64))) {
    return { eligible: false, reason: "trial_used" };
  }
  const used = await context.client
    .from("premium_requests")
    .select("id", { count: "exact", head: true })
    .eq("user_id", appUid)
    .eq("status", "approved")
    .like("payment_screenshot", "TRIAL\\_OFFER\\_%");
  if (!used.error && (used.count ?? 0) > 0) {
    return { eligible: false, reason: "trial_used" };
  }
  return { eligible: true, reason: null };
}

/// Payment destinations from reward_payment_settings. Billing columns win
/// when the owner filled them; the store columns are the fallback; empty
/// everywhere means the app shows the web door instead of a destination.
/// select(*) so a database without the billing columns still answers.
async function paymentSettings(
  context: ServiceContext,
): Promise<{ billing: Record<string, string | null>; store: Record<string, string | null> }> {
  const empty = { instapay_handle: "", instapay_link: null, vodafone_number: "", vodafone_link: null };
  const result = await context.client
    .from("reward_payment_settings")
    .select("*")
    .eq("id", "default")
    .maybeSingle();
  if (result.error || !result.data) return { billing: { ...empty }, store: { ...empty } };
  const row = result.data as Record<string, unknown>;
  const store = {
    instapay_handle: boundedString(row.instapay_handle, 200),
    instapay_link: boundedString(row.instapay_link, 500) || null,
    vodafone_number: boundedString(row.vodafone_number, 64),
    vodafone_link: boundedString(row.vodafone_link, 500) || null,
  };
  const billing = {
    instapay_handle: boundedString(row.billing_instapay_handle, 200) || store.instapay_handle,
    instapay_link: boundedString(row.billing_instapay_link, 500) || store.instapay_link,
    vodafone_number: boundedString(row.billing_vodafone_number, 64) || store.vodafone_number,
    vodafone_link: boundedString(row.billing_vodafone_link, 500) || store.vodafone_link,
  };
  return { billing, store };
}

function destinationConfigured(
  settings: Record<string, string | null>,
  method: string,
): boolean {
  if (method === "instapay") {
    return Boolean(settings.instapay_handle || settings.instapay_link);
  }
  return Boolean(settings.vodafone_number || settings.vodafone_link);
}

/// The coupon the home strip advertises: the web's getActiveDisplayCoupon
/// rule server-side — active, unexpired, not used up, biggest discount.
/// Null is a real answer (no strip), never an error.
async function activeDisplayCoupon(
  context: ServiceContext,
  plans: Record<string, unknown>[],
): Promise<Record<string, unknown> | null> {
  const result = await context.client
    .from("coupon_codes")
    .select("id, code, discount_percent, expiry_date, is_active, used_count, max_uses, applicable_plans, is_public")
    .eq("is_active", true)
    .eq("is_public", true)
    .order("discount_percent", { ascending: false })
    .limit(25);
  if (result.error) return null;
  const now = Date.now();
  const row = asRows(result.data).find((candidate) => {
    const expiry = boundedString(candidate.expiry_date, 64);
    if (expiry && Date.parse(expiry) <= now) return false;
    return billingNumber(candidate.used_count) < billingNumber(candidate.max_uses) &&
      billingNumber(candidate.discount_percent) > 0;
  });
  if (!row) return null;
  const planIds = boundedString(row.applicable_plans, 300)
    .split(",").map((id) => id.trim().toLowerCase()).filter(Boolean);
  const matched = plans.filter((plan) =>
    planIds.includes(boundedString(plan.id, 64).toLowerCase()));
  return {
    id: boundedString(row.id, 120),
    code: boundedString(row.code, 64),
    // Floored, never rounded up: 99.6% is not a free plan.
    percent: Math.floor(billingNumber(row.discount_percent)),
    plan_label: matched
      .map((plan) => boundedString(plan.name_ar, 120) || boundedString(plan.name, 120))
      .filter(Boolean)
      .join(" · "),
    vip: matched.some((plan) =>
      plan.is_lifetime === true || /vip/i.test(boundedString(plan.name, 120))),
    valid_to: boundedString(row.expiry_date, 64) || null,
  };
}

/// One round trip for the billing screen and the home coupon strip.
/// Sections fail soft (empty/null), never a 500 that blanks the screen;
/// an unseeded plans table is an honest empty the app words as such.
async function loadBillingCatalog(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "billing_catalog", 120, 60);
  const [plansResult, trialsResult, settings, user] = await Promise.all([
    context.client
      .from("subscription_plans")
      .select("id, name, name_ar, price, currency, duration_months, features, badge_style, priority_level, is_lifetime, is_active")
      .eq("is_active", true)
      .order("priority_level", { ascending: true })
      .limit(20),
    context.client
      .from("trial_offers")
      .select("duration_days, is_active")
      .eq("is_active", true)
      .order("duration_days", { ascending: true }),
    paymentSettings(context),
    billingUserRow(context, appUid),
  ]);
  const plans = plansResult.error ? [] : asRows(plansResult.data).map((plan) => ({
    id: boundedString(plan.id, 64),
    name: boundedString(plan.name, 120),
    name_ar: boundedString(plan.name_ar, 120) || null,
    price: billingNumber(plan.price),
    currency: boundedString(plan.currency, 12) || "EGP",
    duration_months: Math.max(1, Math.round(billingNumber(plan.duration_months)) || 1),
    features: Array.isArray(plan.features)
      ? plan.features.map((feature) => boundedString(feature, 200)).filter(Boolean).slice(0, 12)
      : [],
    badge_style: boundedString(plan.badge_style, 32) || null,
    is_lifetime: plan.is_lifetime === true,
  })).filter((plan) => plan.id !== "");
  const [membership, eligibility, coupon] = await Promise.all([
    loadMembership(context, appUid, user),
    trialEligibility(context, appUid, user),
    activeDisplayCoupon(context, plans as unknown as Record<string, unknown>[]),
  ]);
  return {
    plans,
    plans_available: !plansResult.error,
    payment_methods: settings.billing,
    store_payment_methods: settings.store,
    trial_offers: trialsResult.error
      ? []
      : asRows(trialsResult.data)
        .map((offer) => Math.round(billingNumber(offer.duration_days)))
        .filter((days) => days === 7 || days === 14 || days === 30),
    trial_eligible: eligibility.eligible,
    trial_reason: eligibility.reason,
    membership,
    active_coupon: coupon,
  };
}

async function loadPlan(
  context: ServiceContext,
  planId: string,
): Promise<Record<string, unknown> | null> {
  const result = await context.client
    .from("subscription_plans")
    .select("id, name, name_ar, price, currency, duration_months, is_lifetime, is_active")
    .eq("id", planId)
    .eq("is_active", true)
    .maybeSingle();
  if (result.error || !result.data) return null;
  return result.data as Record<string, unknown>;
}

/// Coupon verdict shared by validate + submit. Reasons are typed codes the
/// app words in Arabic; the coupon row itself never leaves the server.
async function checkCoupon(
  context: ServiceContext,
  appUid: string,
  code: string,
  planId: string,
): Promise<{ coupon: Record<string, unknown> | null; reason: string | null }> {
  const result = await context.client
    .from("coupon_codes")
    .select("id, code, discount_percent, max_uses, used_count, expiry_date, is_active, applicable_plans")
    .ilike("code", escapeLike(code))
    .limit(1);
  if (result.error) return { coupon: null, reason: "not_available" };
  const coupon = asRows(result.data)[0];
  if (!coupon) return { coupon: null, reason: "coupon_not_found" };
  if (coupon.is_active !== true) return { coupon: null, reason: "coupon_inactive" };
  const expiry = boundedString(coupon.expiry_date, 64);
  if (expiry && Date.parse(expiry) <= Date.now()) {
    return { coupon: null, reason: "coupon_expired" };
  }
  if (billingNumber(coupon.used_count) >= billingNumber(coupon.max_uses)) {
    return { coupon: null, reason: "coupon_used_up" };
  }
  const applicable = boundedString(coupon.applicable_plans, 300)
    .split(",").map((id) => id.trim().toLowerCase()).filter(Boolean);
  if (applicable.length > 0 && !applicable.includes(planId.toLowerCase())) {
    return { coupon: null, reason: "coupon_not_for_plan" };
  }
  const usage = await context.client
    .from("coupon_usages")
    .select("id", { count: "exact", head: true })
    .eq("coupon_id", boundedString(coupon.id, 120))
    .eq("user_id", appUid);
  if (!usage.error && (usage.count ?? 0) > 0) {
    return { coupon: null, reason: "coupon_already_used" };
  }
  return { coupon, reason: null };
}

/// Discount preview. Rate-limited hard: this is the code-guessing surface.
async function validateCoupon(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const code = boundedString(body.code, 64).toUpperCase();
  const planId = boundedString(body.plan_id, 64);
  if (!code || !planId) throw new Error("validation");
  await parityRateLimit(context, appUid, "coupon_validate", 10, 60);
  const plan = await loadPlan(context, planId);
  if (!plan) throw new Error("plan_unavailable");
  const price = billingNumber(plan.price);
  const { coupon, reason } = await checkCoupon(context, appUid, code, planId);
  if (!coupon) {
    return { valid: false, reason, discount_percent: 0, plan_price: price, amount_after: price };
  }
  const percent = Math.max(0, Math.min(100, Math.floor(billingNumber(coupon.discount_percent))));
  return {
    valid: true,
    reason: null,
    discount_percent: percent,
    plan_price: price,
    amount_after: moneyRound(price * (1 - percent / 100)),
  };
}

function validReceipt(value: unknown, maxChars: number): string {
  const receipt = typeof value === "string" ? value.trim() : "";
  if (!receipt) return "";
  if (receipt.length > maxChars) throw new Error("receipt_too_large");
  if (!RECEIPT_DATA_URL.test(receipt)) throw new Error("validation");
  return receipt;
}

function clientRequestId(body: Record<string, unknown>): string | null {
  const value = boundedString(body.client_request_id, 80);
  return CLIENT_REQUEST_ID.test(value) ? value : null;
}

/// Insert one premium_requests row, deduped on client_request_id when the
/// column exists. Pre-migration the column is missing: the insert retries
/// without it (fail-soft) and only the dedupe is lost until it lands.
async function insertPremiumRequest(
  context: ServiceContext,
  row: Record<string, unknown>,
  requestKey: string | null,
): Promise<Record<string, unknown>> {
  if (requestKey) {
    const existing = await context.client
      .from("premium_requests")
      .select("id, status")
      .eq("user_id", row.user_id as string)
      .eq("client_request_id", requestKey)
      .maybeSingle();
    if (!existing.error && existing.data) {
      return { ...(existing.data as Record<string, unknown>), deduplicated: true };
    }
  }
  const attempt = async (withKey: boolean) => context.client
    .from("premium_requests")
    .insert(withKey && requestKey ? { ...row, client_request_id: requestKey } : row)
    .select("id, status")
    .single();
  let inserted = await attempt(true);
  if (inserted.error && requestKey &&
      /client_request_id/.test(inserted.error.message ?? "")) {
    inserted = await attempt(false);
  }
  if (inserted.error || !inserted.data) {
    const message = inserted.error?.message ?? "";
    if (/already have an active paid|already used a free trial/i.test(message)) {
      throw new Error("trial_unavailable");
    }
    if (/duplicate|unique/i.test(message) && requestKey) {
      const existing = await context.client
        .from("premium_requests")
        .select("id, status")
        .eq("user_id", row.user_id as string)
        .eq("client_request_id", requestKey)
        .maybeSingle();
      if (!existing.error && existing.data) {
        return { ...(existing.data as Record<string, unknown>), deduplicated: true };
      }
    }
    throw new Error("conflict");
  }
  return inserted.data as Record<string, unknown>;
}

async function pendingRequestCount(
  context: ServiceContext,
  appUid: string,
): Promise<number> {
  const result = await context.client
    .from("premium_requests")
    .select("id", { count: "exact", head: true })
    .eq("user_id", appUid)
    .in("status", ["pending", "needs_info"]);
  return result.error ? 0 : result.count ?? 0;
}

/// Manual payment request (or instant 100%-coupon activation). The amount
/// is recomputed here from the plan row and the coupon row; status is
/// pending unless the server itself redeemed a 100% coupon.
async function submitBillingRequest(
  context: ServiceContext,
  appUid: string,
  claims: FirebaseClaims,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const planId = boundedString(body.plan_id, 64);
  const method = boundedString(body.payment_method, 32).toLowerCase();
  const couponCode = boundedString(body.coupon_code, 64).toUpperCase();
  if (!planId || (method !== "instapay" && method !== "vodafone")) {
    throw new Error("validation");
  }
  await parityRateLimit(context, appUid, "billing_submit_request", 5, 3600);
  const plan = await loadPlan(context, planId);
  if (!plan || billingNumber(plan.price) <= 0) throw new Error("plan_unavailable");
  const price = billingNumber(plan.price);

  let coupon: Record<string, unknown> | null = null;
  let percent = 0;
  if (couponCode) {
    const checked = await checkCoupon(context, appUid, couponCode, planId);
    if (!checked.coupon) throw new Error(checked.reason ?? "coupon_not_found");
    coupon = checked.coupon;
    percent = Math.max(0, Math.min(100, Math.floor(billingNumber(coupon.discount_percent))));
  }
  const amount = moneyRound(price * (1 - percent / 100));
  const user = await billingUserRow(context, appUid);
  const name = boundedString(user?.name, MAX_NAME_LENGTH) ||
    boundedString(claims.name, MAX_NAME_LENGTH) || "عضو QuizSpace";
  const email = boundedString(user?.email, MAX_EMAIL_LENGTH) ||
    boundedString(claims.email, MAX_EMAIL_LENGTH);
  const requestKey = clientRequestId(body);
  const requestId = `req_${Date.now()}_${crypto.randomUUID().slice(0, 8)}`;
  const baseRow = {
    id: requestId,
    user_id: appUid,
    name,
    email,
    plan_id: planId,
    plan_name: boundedString(plan.name, 120) || planId,
    plan_price: price,
    coupon_id: coupon ? boundedString(coupon.id, 120) : null,
  };

  if (percent === 100 && coupon) {
    // Instant activation is the database's, under the coupon row lock.
    const redeemed = await context.client.rpc("redeem_coupon_for_user_for", {
      p_actor_uid: appUid,
      p_coupon_id: boundedString(coupon.id, 120),
      p_plan_id: planId,
      p_order_id: requestId,
    });
    if (redeemed.error) {
      if (rpcMissing(redeemed.error)) throw new Error("not_available");
      const message = redeemed.error.message ?? "";
      if (/already used/i.test(message)) throw new Error("coupon_already_used");
      if (/inactive or expired/i.test(message)) throw new Error("coupon_expired");
      if (/limit reached/i.test(message)) throw new Error("coupon_used_up");
      if (/not valid for this plan/i.test(message)) throw new Error("coupon_not_for_plan");
      throw new Error("conflict");
    }
    // The sentinel row the web leaves, best-effort: activation already
    // happened, a failed history row must not report failure.
    let stored: Record<string, unknown> = { id: requestId, status: "approved" };
    try {
      stored = await insertPremiumRequest(context, {
        ...baseRow,
        amount: 0,
        payment_method: method,
        payment_screenshot: "PROMO_100_FREE",
        status: "approved",
      }, requestKey);
    } catch (_) {
      // History only; membership below is the truth the app shows.
    }
    return {
      request_id: boundedString(stored.id, 120) || requestId,
      status: "approved",
      amount: 0,
      membership: await loadMembership(context, appUid),
    };
  }

  const receipt = validReceipt(body.receipt_base64, BILLING_RECEIPT_MAX_CHARS);
  if (!receipt) throw new Error("receipt_required");
  const settings = await paymentSettings(context);
  if (!destinationConfigured(settings.billing, method)) {
    throw new Error("payment_unavailable");
  }
  if (await pendingRequestCount(context, appUid) >= 3) {
    throw new Error("too_many_pending");
  }
  const stored = await insertPremiumRequest(context, {
    ...baseRow,
    amount,
    payment_method: method,
    payment_screenshot: receipt,
    status: "pending",
  }, requestKey);
  return {
    request_id: boundedString(stored.id, 120) || requestId,
    status: boundedString(stored.status, 32) || "pending",
    amount,
    deduplicated: stored.deduplicated === true,
  };
}

/// Trial request: the sentinel row, pending admin approval, exactly the
/// web's shape. Eligibility is checked here and again by the DB guard.
async function requestTrial(
  context: ServiceContext,
  appUid: string,
  claims: FirebaseClaims,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const days = Number(body.duration_days);
  if (days !== 7 && days !== 14 && days !== 30) throw new Error("validation");
  await parityRateLimit(context, appUid, "billing_request_trial", 3, 86400);
  const offer = await context.client
    .from("trial_offers")
    .select("duration_days, is_active")
    .eq("duration_days", days)
    .eq("is_active", true)
    .maybeSingle();
  if (offer.error || !offer.data) throw new Error("trial_unavailable");
  const user = await billingUserRow(context, appUid);
  const eligibility = await trialEligibility(context, appUid, user);
  if (!eligibility.eligible) throw new Error("trial_unavailable");
  const pendingTrial = await context.client
    .from("premium_requests")
    .select("id", { count: "exact", head: true })
    .eq("user_id", appUid)
    .in("status", ["pending", "needs_info"])
    .like("payment_screenshot", "TRIAL\\_OFFER\\_%");
  if (!pendingTrial.error && (pendingTrial.count ?? 0) > 0) {
    throw new Error("trial_unavailable");
  }
  const stored = await insertPremiumRequest(context, {
    id: `trial_${days}d_${Date.now()}_${crypto.randomUUID().slice(0, 6)}`,
    user_id: appUid,
    name: boundedString(user?.name, MAX_NAME_LENGTH) ||
      boundedString(claims.name, MAX_NAME_LENGTH) || "عضو QuizSpace",
    email: boundedString(user?.email, MAX_EMAIL_LENGTH) ||
      boundedString(claims.email, MAX_EMAIL_LENGTH),
    plan_id: null,
    plan_name: `باقة تجريبية ${days} يوماً`,
    plan_price: null,
    amount: 0,
    payment_method: "request",
    payment_screenshot: `TRIAL_OFFER_${days}_DAYS`,
    coupon_id: null,
    status: "pending",
  }, clientRequestId(body));
  return {
    request_id: boundedString(stored.id, 120),
    status: boundedString(stored.status, 32) || "pending",
    deduplicated: stored.deduplicated === true,
  };
}

/// Own request history. The receipt itself never comes back — only whether
/// one was attached — so history stays light and private.
async function loadMyBillingRequests(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "billing_my_requests", 120, 60);
  const requested = Number(body.limit);
  const limit = Number.isInteger(requested) ? Math.min(Math.max(requested, 1), 50) : 20;
  const offset = boundedOffset(body);
  const result = await context.client
    .from("premium_requests")
    .select("id, plan_id, plan_name, plan_price, amount, payment_method, payment_screenshot, status, reject_reason, created_at")
    .eq("user_id", appUid)
    .order("created_at", { ascending: false })
    .range(offset, offset + limit - 1);
  if (result.error) throw new Error("not_available");
  return {
    requests: asRows(result.data).map((row) => {
      const shot = typeof row.payment_screenshot === "string" ? row.payment_screenshot : "";
      return {
        id: boundedString(row.id, 120),
        plan_id: boundedString(row.plan_id, 64) || null,
        plan_name: boundedString(row.plan_name, 160),
        plan_price: row.plan_price === null ? null : billingNumber(row.plan_price),
        amount: row.amount === null ? null : billingNumber(row.amount),
        payment_method: boundedString(row.payment_method, 32) || null,
        status: boundedString(row.status, 32) || "pending",
        reject_reason: boundedString(row.reject_reason, 500) || null,
        created_at: boundedString(row.created_at, 64) || null,
        has_receipt: shot.startsWith("data:image/"),
        is_trial: shot.startsWith("TRIAL_OFFER_"),
        is_promo_free: shot === "PROMO_100_FREE",
      };
    }),
  };
}

/// Store cash order for a points bundle: the reward_store_orders flow the
/// web uses, amount and points read from the item row by the RPC.
async function createStoreCashOrder(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const itemId = boundedString(body.item_id, 100);
  const method = boundedString(body.payment_method, 32).toLowerCase();
  const reference = boundedString(body.payment_reference, 200);
  if (!itemId || (method !== "vodafone_cash" && method !== "instapay")) {
    throw new Error("validation");
  }
  const receipt = validReceipt(body.receipt_base64, STORE_RECEIPT_MAX_CHARS);
  if (!reference && !receipt) throw new Error("receipt_required");
  await parityRateLimit(context, appUid, "store_cash_order", 5, 3600);
  const settings = await paymentSettings(context);
  if (!destinationConfigured(settings.store, method)) {
    throw new Error("payment_unavailable");
  }
  const pending = await context.client
    .from("reward_store_orders")
    .select("id", { count: "exact", head: true })
    .eq("user_id", appUid)
    .eq("status", "pending");
  if (!pending.error && (pending.count ?? 0) >= 3) {
    throw new Error("too_many_pending");
  }
  const result = await context.client.rpc("create_reward_points_order_for", {
    p_actor_uid: appUid,
    p_item_id: itemId,
    p_payment_method: method,
    p_payment_reference: reference || null,
    p_receipt_url: receipt || null,
    p_client_request_id: clientRequestId(body),
  });
  if (result.error) {
    if (rpcMissing(result.error)) throw new Error("not_available");
    const message = result.error.message ?? "";
    if (/not found/i.test(message)) throw new Error("not_found");
    throw new Error("conflict");
  }
  const order = asObject(result.data);
  return {
    order_id: boundedString(order.order_id, 120),
    status: boundedString(order.status, 32) || "pending",
    amount_egp: billingNumber(order.amount_egp),
    reward_points: Math.round(billingNumber(order.reward_points)),
    deduplicated: order.deduplicated === true,
  };
}

/// Own store orders with item names — a read the web never gave members.
async function loadMyStoreOrders(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "store_my_orders", 120, 60);
  const requested = Number(body.limit);
  const limit = Number.isInteger(requested) ? Math.min(Math.max(requested, 1), 50) : 20;
  const offset = boundedOffset(body);
  const result = await context.client
    .from("reward_store_orders")
    .select("id, item_id, amount_points, amount_egp, payment_method, status, notes, created_at")
    .eq("user_id", appUid)
    .order("created_at", { ascending: false })
    .range(offset, offset + limit - 1);
  if (result.error) throw new Error("not_available");
  const orders = asRows(result.data);
  const itemIds = [...new Set(orders.map((order) => boundedString(order.item_id, 100)).filter(Boolean))];
  const names = new Map<string, string>();
  if (itemIds.length > 0) {
    const items = await context.client
      .from("reward_store_items")
      .select("id, name, name_ar")
      .in("id", itemIds);
    if (!items.error) {
      for (const item of asRows(items.data)) {
        names.set(
          boundedString(item.id, 100),
          boundedString(item.name_ar, 160) || boundedString(item.name, 160),
        );
      }
    }
  }
  return {
    orders: orders.map((order) => ({
      id: boundedString(order.id, 120),
      item_id: boundedString(order.item_id, 100),
      item_name: names.get(boundedString(order.item_id, 100)) ?? "",
      amount_points: Math.round(billingNumber(order.amount_points)),
      amount_egp: billingNumber(order.amount_egp),
      payment_method: boundedString(order.payment_method, 32),
      status: boundedString(order.status, 32) || "pending",
      notes: boundedString(order.notes, 500) || null,
      created_at: boundedString(order.created_at, 64) || null,
    })),
  };
}

/// ---------------------------------------------------------------------------
/// Parity Pack 4 — community feed + direct messages (+ report/block).
///
/// Web contracts (ExtraFeatures.CommunitySection, MessageInbox.tsx,
/// db.ts community/DM functions): posts with a 2-minute owner edit/delete
/// window (admin any time), six reactions plus the older like toggle,
/// admin-only viewer insights, DMs with read receipts, sender-only delete
/// and an inbox notification carrying a 200-char preview. The web has no
/// comments and no report/block at all; report/block here is the minimum
/// UGC safety layer (content_reports + user_blocks, migration
/// 20261214000000) and is flagged for the owner to mirror on the web.
///
/// Every action is scoped by the uid resolved from the Firebase token;
/// author/sender snapshots are derived from the users row here, never
/// accepted from the client (the web supplies them — do not port that).
/// Reads paginate by (created_at, id) cursor; the web loads whole tables.
/// Until the migration lands, block filtering fails soft (empty sets) and
/// the wrapper/report/block actions answer not_available.
/// ---------------------------------------------------------------------------

const COMMUNITY_REACTIONS = ["like", "love", "laugh", "wow", "sad", "fire"];
const REPORT_REASONS = ["spam", "harassment", "hate", "sexual", "violence", "scam", "other"];
const SOCIAL_ID_PATTERN = /^[A-Za-z0-9_-]{1,160}$/;
/// Uids interpolated into PostgREST or() filters must be filter-safe.
const SOCIAL_UID_PATTERN = /^[A-Za-z0-9_-]{1,256}$/;

/// True when PostgREST/Postgres says the table is not there yet — the
/// community/DM migration has not been applied to this database.
function tableMissing(error: { message?: string; code?: string } | null): boolean {
  if (!error) return false;
  const message = error.message ?? "";
  return error.code === "PGRST205" || error.code === "42P01" ||
    message.includes("Could not find the table") ||
    message.includes("does not exist");
}

async function socialUserRow(
  context: ServiceContext,
  uid: string,
): Promise<Record<string, unknown> | null> {
  const result = await context.client
    .from("users")
    .select("uid, name, photo_url, custom_id, active_frame_id, badge_symbol, badge_color, badge_tier, name_color, is_admin, is_suspended")
    .eq("uid", uid)
    .maybeSingle();
  if (result.error) throw new Error("conflict");
  return result.data ? result.data as Record<string, unknown> : null;
}

function socialIsAdmin(row: Record<string, unknown> | null, _uid: string): boolean {
  // No hardcoded super-admin uid (31 Dec 2026): the Cosmo admin row works
  // through users.is_admin like every other admin. A suspended admin is not
  // an admin actor (20270101060000_roles_hardening.sql); every row passed
  // here selects is_suspended alongside is_admin.
  return row?.is_admin === true && row?.is_suspended !== true;
}

/// Writes refuse a suspended account the way the web's moderation expects;
/// reads stay open so the member can still see the community.
async function requireSocialWriter(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  const row = await socialUserRow(context, appUid);
  if (!row) throw new Error("not_found");
  if (row.is_suspended === true) {
    throw new Error("suspended");
  }
  return row;
}

/// Who I blocked and who blocked me. Either direction hides posts and
/// stops DMs. Fail-soft to empty sets until user_blocks exists.
async function blockSets(
  context: ServiceContext,
  appUid: string,
): Promise<{ mine: Set<string>; theirs: Set<string>; available: boolean }> {
  const [mineResult, theirsResult] = await Promise.all([
    context.client.from("user_blocks").select("blocked_id")
      .eq("blocker_id", appUid).limit(1000),
    context.client.from("user_blocks").select("blocker_id")
      .eq("blocked_id", appUid).limit(1000),
  ]);
  if (mineResult.error || theirsResult.error) {
    if (tableMissing(mineResult.error) || tableMissing(theirsResult.error)) {
      return { mine: new Set(), theirs: new Set(), available: false };
    }
    throw new Error("conflict");
  }
  const mine = new Set(((mineResult.data ?? []) as Record<string, unknown>[])
    .map((row) => boundedString(row.blocked_id, MAX_UID_LENGTH)).filter(Boolean));
  const theirs = new Set(((theirsResult.data ?? []) as Record<string, unknown>[])
    .map((row) => boundedString(row.blocker_id, MAX_UID_LENGTH)).filter(Boolean));
  return { mine, theirs, available: true };
}

function socialCursor(body: Record<string, unknown>): { createdAt: string; id: string } | null {
  const createdAt = boundedString(body.cursor_created_at, 64);
  const id = boundedString(body.cursor_id, 160);
  if (!createdAt && !id) return null;
  if (!createdAt || !SOCIAL_ID_PATTERN.test(id) || Number.isNaN(Date.parse(createdAt))) {
    throw new Error("validation");
  }
  return { createdAt: new Date(createdAt).toISOString(), id };
}

function socialLimit(body: Record<string, unknown>, fallback: number, cap: number): number {
  const requested = Number(body.limit);
  return Number.isInteger(requested) ? Math.min(Math.max(requested, 1), cap) : fallback;
}

function clientRequestKey(body: Record<string, unknown>): string | null {
  const raw = boundedString(body.client_request_id, 80);
  return /^[A-Za-z0-9-]{8,80}$/.test(raw) ? raw : null;
}

/// Maps a *_for wrapper refusal to the typed code the app prints in Arabic.
async function socialRpc(
  context: ServiceContext,
  name: string,
  args: Record<string, unknown>,
): Promise<unknown> {
  try {
    return await rpcFor(context, name, args);
  } catch (error) {
    const message = rpcRefusal(error);
    if (message === "not_available") throw error;
    if (message.includes("window has expired")) throw new Error("edit_window_expired");
    if (message.includes("Not authorized")) throw new Error("forbidden");
    if (message.includes("not found")) throw new Error("not_found");
    if (message.includes("Invalid")) throw new Error("validation");
    throw new Error("conflict");
  }
}

function communityPostShape(
  row: Record<string, unknown>,
  appUid: string,
  isAdmin: boolean,
  authors: Map<string, Record<string, unknown>>,
  reactions: Map<string, { counts: Record<string, number>; myReaction: string | null }>,
): Record<string, unknown> {
  const authorId = boundedString(row.author_id, MAX_UID_LENGTH);
  const author = authors.get(authorId);
  const createdAt = boundedString(row.created_at, 64);
  const createdMs = Date.parse(createdAt);
  const isMine = authorId === appUid;
  const withinWindow = Number.isFinite(createdMs) &&
    Date.now() - createdMs <= 2 * 60 * 1000;
  const likedBy = Array.isArray(row.liked_by) ? row.liked_by : [];
  const entry = reactions.get(boundedString(row.id, 160));
  return {
    id: row.id,
    text: boundedString(row.text, 5000),
    author_id: authorId,
    author_name: boundedString(row.author_name, 160) ||
      boundedString(author?.name, 160) || "عضو QuizSpace",
    author_photo_url: boundedString(author?.photo_url, MAX_PHOTO_LENGTH),
    author_custom_id: boundedString(author?.custom_id, 80),
    author_frame_id: boundedString(author?.active_frame_id, 100),
    author_badge_tier: boundedString(row.author_badge_tier, 40) || "none",
    author_name_color: boundedString(row.author_name_color, 40) || "default",
    like_count: Number(row.likes ?? 0),
    liked_by_me: likedBy.includes(appUid),
    reactions: entry?.counts ?? {},
    my_reaction: entry?.myReaction ?? null,
    is_mine: isMine,
    can_edit: isAdmin || (isMine && withinWindow),
    can_delete: isAdmin || (isMine && withinWindow),
    can_edit_until: isMine && Number.isFinite(createdMs)
      ? new Date(createdMs + 2 * 60 * 1000).toISOString()
      : null,
    // Viewer insights are admin-only on the web; everyone else gets null,
    // never a count the web would have hidden from them.
    views_count: isAdmin ? Number(row.views_count ?? 0) : null,
    created_at: createdAt || null,
    updated_at: boundedString(row.updated_at, 64) || null,
  };
}

async function enrichCommunityPosts(
  context: ServiceContext,
  appUid: string,
  isAdmin: boolean,
  rows: Record<string, unknown>[],
): Promise<Record<string, unknown>[]> {
  if (rows.length === 0) return [];
  const postIds = rows.map((row) => boundedString(row.id, 160)).filter(Boolean);
  const authorIds = [...new Set(rows
    .map((row) => boundedString(row.author_id, MAX_UID_LENGTH)).filter(Boolean))];
  const [authorsResult, reactionsResult] = await Promise.all([
    context.client.from("users")
      .select("uid, name, photo_url, custom_id, active_frame_id")
      .in("uid", authorIds),
    context.client.from("post_reactions")
      .select("post_id, user_id, reaction")
      .in("post_id", postIds)
      .limit(5000),
  ]);
  const authors = new Map<string, Record<string, unknown>>();
  if (!authorsResult.error) {
    for (const author of (authorsResult.data ?? []) as Record<string, unknown>[]) {
      authors.set(boundedString(author.uid, MAX_UID_LENGTH), author);
    }
  }
  const reactions = new Map<string, { counts: Record<string, number>; myReaction: string | null }>();
  if (!reactionsResult.error) {
    for (const row of (reactionsResult.data ?? []) as Record<string, unknown>[]) {
      const postId = boundedString(row.post_id, 160);
      const reaction = boundedString(row.reaction, 20);
      if (!postId || !COMMUNITY_REACTIONS.includes(reaction)) continue;
      const entry = reactions.get(postId) ?? { counts: {}, myReaction: null };
      entry.counts[reaction] = (entry.counts[reaction] ?? 0) + 1;
      if (boundedString(row.user_id, MAX_UID_LENGTH) === appUid) {
        entry.myReaction = reaction;
      }
      reactions.set(postId, entry);
    }
  }
  return rows.map((row) => communityPostShape(row, appUid, isAdmin, authors, reactions));
}

async function loadCommunityFeed(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "community_feed", 120, 60);
  const limit = socialLimit(body, 20, 30);
  const cursor = socialCursor(body);
  const [actor, blocks] = await Promise.all([
    socialUserRow(context, appUid),
    blockSets(context, appUid),
  ]);
  const isAdmin = socialIsAdmin(actor, appUid);

  let query = context.client
    .from("community_posts")
    .select("id, text, author_id, author_name, author_badge_tier, author_name_color, likes, liked_by, views_count, created_at, updated_at");
  if (cursor) {
    query = query.or(
      `created_at.lt.${cursor.createdAt},and(created_at.eq.${cursor.createdAt},id.lt.${cursor.id})`,
    );
  }
  const result = await query
    .order("created_at", { ascending: false })
    .order("id", { ascending: false })
    .limit(limit + 1);
  if (result.error) throw new Error("conflict");
  const rows = (result.data ?? []) as Record<string, unknown>[];
  const page = rows.slice(0, limit);
  const visible = page.filter((row) => {
    const authorId = boundedString(row.author_id, MAX_UID_LENGTH);
    return authorId === appUid || (!blocks.mine.has(authorId) && !blocks.theirs.has(authorId));
  });
  const last = page[page.length - 1];
  return {
    posts: await enrichCommunityPosts(context, appUid, isAdmin, visible),
    is_admin: isAdmin,
    blocks_available: blocks.available,
    next_cursor: rows.length > limit && last
      ? { created_at: boundedString(last.created_at, 64), id: boundedString(last.id, 160) }
      : null,
  };
}

async function createCommunityPost(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const text = boundedString(body.text, 5000);
  if (!text) throw new Error("validation");
  await parityRateLimit(context, appUid, "community_post_create", 10, 3600);
  await parityRateLimit(context, appUid, "community_post_create_day", 30, 86400);
  const actor = await requireSocialWriter(context, appUid);
  // Idempotent on the client key: a retried publish returns the post that
  // already landed instead of writing a twin.
  const key = clientRequestKey(body);
  const id = key ? `cp-${key}` : `cp-${crypto.randomUUID()}`;
  const inserted = await context.client
    .from("community_posts")
    .insert({
      id,
      text,
      author_id: appUid,
      author_name: boundedString(actor.name, 160) || "عضو QuizSpace",
      author_badge_symbol: boundedString(actor.badge_symbol, 40),
      author_badge_color: boundedString(actor.badge_color, 40),
      author_badge_tier: boundedString(actor.badge_tier, 40) || "none",
      author_name_color: boundedString(actor.name_color, 40) || "default",
      likes: 0,
      liked_by: [],
    })
    .select("id, text, author_id, author_name, author_badge_tier, author_name_color, likes, liked_by, views_count, created_at, updated_at")
    .maybeSingle();
  if (inserted.error) {
    if (inserted.error.code === "23505" && key) {
      const existing = await context.client
        .from("community_posts")
        .select("id, text, author_id, author_name, author_badge_tier, author_name_color, likes, liked_by, views_count, created_at, updated_at")
        .eq("id", id)
        .eq("author_id", appUid)
        .maybeSingle();
      if (!existing.error && existing.data) {
        const posts = await enrichCommunityPosts(
          context, appUid, socialIsAdmin(actor, appUid),
          [existing.data as Record<string, unknown>],
        );
        return { post: posts[0] };
      }
    }
    throw new Error("conflict");
  }
  const posts = await enrichCommunityPosts(
    context, appUid, socialIsAdmin(actor, appUid),
    [inserted.data as Record<string, unknown>],
  );
  return { post: posts[0] };
}

async function updateCommunityPost(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const postId = boundedString(body.post_id, 160);
  const text = boundedString(body.text, 5000);
  if (!SOCIAL_ID_PATTERN.test(postId) || !text) throw new Error("validation");
  await parityRateLimit(context, appUid, "community_post_update", 30, 3600);
  const actor = await requireSocialWriter(context, appUid);
  const data = await socialRpc(context, "update_community_post_for", {
    p_actor_uid: appUid,
    p_post_id: postId,
    p_text: text,
  });
  const row = asObject(data);
  if (!boundedString(row.id, 160)) throw new Error("not_found");
  const posts = await enrichCommunityPosts(
    context, appUid, socialIsAdmin(actor, appUid), [row],
  );
  return { post: posts[0] };
}

async function deleteCommunityPost(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const postId = boundedString(body.post_id, 160);
  if (!SOCIAL_ID_PATTERN.test(postId)) throw new Error("validation");
  await parityRateLimit(context, appUid, "community_post_delete", 30, 3600);
  await requireSocialWriter(context, appUid);
  const deleted = await socialRpc(context, "delete_community_post_for", {
    p_actor_uid: appUid,
    p_post_id: postId,
  });
  if (deleted !== true) throw new Error("not_found");
  return { deleted: true, post_id: postId };
}

async function toggleCommunityLike(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const postId = boundedString(body.post_id, 160);
  if (!SOCIAL_ID_PATTERN.test(postId)) throw new Error("validation");
  await parityRateLimit(context, appUid, "community_post_like", 120, 3600);
  await requireSocialWriter(context, appUid);
  const data = await socialRpc(context, "toggle_post_like_for", {
    p_actor_uid: appUid,
    p_post_id: postId,
  });
  const row = asObject(data);
  const likedBy = Array.isArray(row.liked_by) ? row.liked_by : [];
  // Count + mine only; the web ships the whole liked_by array, we do not.
  return {
    post_id: postId,
    like_count: Number(row.likes ?? likedBy.length),
    liked_by_me: likedBy.includes(appUid),
  };
}

async function toggleCommunityReaction(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const postId = boundedString(body.post_id, 160);
  const reaction = boundedString(body.reaction, 20);
  if (!SOCIAL_ID_PATTERN.test(postId) || !COMMUNITY_REACTIONS.includes(reaction)) {
    throw new Error("validation");
  }
  await parityRateLimit(context, appUid, "community_post_react", 120, 3600);
  await requireSocialWriter(context, appUid);
  const data = await socialRpc(context, "toggle_post_reaction_for", {
    p_actor_uid: appUid,
    p_post_id: postId,
    p_reaction: reaction,
  });
  const row = asObject(data);
  const counts = row.counts && typeof row.counts === "object"
    ? row.counts as Record<string, unknown>
    : {};
  return {
    post_id: postId,
    reactions: Object.fromEntries(
      COMMUNITY_REACTIONS
        .filter((name) => Number(counts[name] ?? 0) > 0)
        .map((name) => [name, Number(counts[name])]),
    ),
    my_reaction: boundedString(row.myReaction ?? row.my_reaction, 20) || null,
  };
}

/// Admin-only viewer insights, as on the web. View recording itself still
/// happens on the web card; the app reads the same counters honestly.
async function loadCommunityInsights(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const postId = boundedString(body.post_id, 160);
  if (!SOCIAL_ID_PATTERN.test(postId)) throw new Error("validation");
  await parityRateLimit(context, appUid, "community_post_insights", 60, 60);
  const actor = await socialUserRow(context, appUid);
  if (!socialIsAdmin(actor, appUid)) throw new Error("forbidden");
  const result = await context.client
    .from("community_posts")
    .select("id, views_count, viewers")
    .eq("id", postId)
    .maybeSingle();
  if (result.error) throw new Error("conflict");
  if (!result.data) throw new Error("not_found");
  const row = result.data as Record<string, unknown>;
  const viewers = (Array.isArray(row.viewers) ? row.viewers : [])
    .filter((viewer) => viewer && typeof viewer === "object")
    .slice(0, 200)
    .map((viewer) => {
      const entry = viewer as Record<string, unknown>;
      return {
        user_id: boundedString(entry.userId ?? entry.user_id, MAX_UID_LENGTH),
        user_name: boundedString(entry.userName ?? entry.user_name, 160),
        created_at: boundedString(entry.createdAt ?? entry.created_at, 64) || null,
      };
    });
  return { post_id: postId, views_count: Number(row.views_count ?? 0), viewers };
}

// --- Report + block (new; the web has neither) --------------------------------

async function reportContent(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const targetType = boundedString(body.target_type, 20);
  const targetId = boundedString(body.target_id, 160);
  const reason = boundedString(body.reason, 20);
  const details = boundedString(body.details, 1000);
  if (!["post", "message", "user"].includes(targetType) ||
      !SOCIAL_ID_PATTERN.test(targetId) || !REPORT_REASONS.includes(reason)) {
    throw new Error("validation");
  }
  await parityRateLimit(context, appUid, "content_report", 20, 86400);
  const actor = await requireSocialWriter(context, appUid);

  // Resolve the target server-side; a report about nothing, or about
  // yourself, is a validation error, not a row.
  let targetUserId = "";
  let preview = "";
  if (targetType === "post") {
    const post = await context.client.from("community_posts")
      .select("author_id, text").eq("id", targetId).maybeSingle();
    if (post.error) throw new Error("conflict");
    if (!post.data) throw new Error("not_found");
    targetUserId = boundedString((post.data as Record<string, unknown>).author_id, MAX_UID_LENGTH);
    preview = boundedString((post.data as Record<string, unknown>).text, 120);
  } else if (targetType === "message") {
    const message = await context.client.from("direct_messages")
      .select("sender_id, receiver_id, text").eq("id", targetId).maybeSingle();
    if (message.error) throw new Error("conflict");
    if (!message.data) throw new Error("not_found");
    const row = message.data as Record<string, unknown>;
    const sender = boundedString(row.sender_id, MAX_UID_LENGTH);
    const receiver = boundedString(row.receiver_id, MAX_UID_LENGTH);
    // Only a party to the conversation may report a message in it.
    if (appUid !== sender && appUid !== receiver) throw new Error("forbidden");
    targetUserId = sender;
    preview = boundedString(row.text, 120);
  } else {
    const user = await socialUserRow(context, targetId);
    if (!user) throw new Error("not_found");
    targetUserId = targetId;
    preview = boundedString(user.name, 120);
  }
  if (!targetUserId || targetUserId === appUid) throw new Error("validation");

  const inserted = await context.client.from("content_reports").insert({
    id: `rep-${crypto.randomUUID()}`,
    reporter_id: appUid,
    target_type: targetType,
    target_id: targetId,
    target_user_id: targetUserId,
    reason,
    details,
  });
  if (inserted.error) {
    if (tableMissing(inserted.error)) throw new Error("not_available");
    if (inserted.error.code === "23505") throw new Error("already_reported");
    throw new Error("conflict");
  }

  // Admins hear about it in the same inbox the web already watches.
  // Best-effort: the report row is the record, the bell is a courtesy.
  try {
    const admins = await context.client.from("users")
      .select("uid").eq("is_admin", true).limit(20);
    const reporterName = boundedString(actor.name, 160) || "عضو";
    const kindLabel = targetType === "post"
      ? "منشور مجتمع"
      : targetType === "message"
      ? "رسالة مباشرة"
      : "حساب عضو";
    const rows = ((admins.data ?? []) as Record<string, unknown>[])
      .map((admin) => boundedString(admin.uid, MAX_UID_LENGTH))
      .filter((uid) => uid && uid !== appUid)
      .map((uid) => ({
        id: `notif-${crypto.randomUUID()}`,
        user_id: uid,
        type: "admin_alert",
        title: "بلاغ محتوى جديد",
        body: `${reporterName} بلّغ عن ${kindLabel} (${reason})${preview ? `: "${preview}"` : ""}`,
        sender_name: reporterName,
        link: targetType === "message" ? "#/dashboard/messages" : "#/dashboard/community",
        resource_type: targetType,
        resource_id: targetId,
        is_read: false,
      }));
    if (rows.length > 0) await context.client.from("notifications").insert(rows);
  } catch (_) {
    // The report already landed.
  }
  return { reported: true, target_type: targetType, target_id: targetId };
}

async function toggleUserBlock(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const targetId = boundedString(body.user_id, MAX_UID_LENGTH);
  if (!SOCIAL_UID_PATTERN.test(targetId) || targetId === appUid || typeof body.blocked !== "boolean") {
    throw new Error("validation");
  }
  await parityRateLimit(context, appUid, "user_block_toggle", 60, 3600);
  await requireSocialWriter(context, appUid);
  const target = await socialUserRow(context, targetId);
  if (!target) throw new Error("not_found");
  if (body.blocked) {
    const inserted = await context.client.from("user_blocks").insert({
      blocker_id: appUid,
      blocked_id: targetId,
    });
    if (inserted.error && inserted.error.code !== "23505") {
      if (tableMissing(inserted.error)) throw new Error("not_available");
      throw new Error("conflict");
    }
  } else {
    const removed = await context.client.from("user_blocks").delete()
      .eq("blocker_id", appUid).eq("blocked_id", targetId);
    if (removed.error) {
      if (tableMissing(removed.error)) throw new Error("not_available");
      throw new Error("conflict");
    }
  }
  return { user_id: targetId, blocked: body.blocked };
}

async function loadBlockedUsers(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "user_blocks_list", 60, 60);
  const result = await context.client.from("user_blocks")
    .select("blocked_id, created_at")
    .eq("blocker_id", appUid)
    .order("created_at", { ascending: false })
    .limit(200);
  if (result.error) {
    if (tableMissing(result.error)) throw new Error("not_available");
    throw new Error("conflict");
  }
  const rows = (result.data ?? []) as Record<string, unknown>[];
  const ids = rows.map((row) => boundedString(row.blocked_id, MAX_UID_LENGTH)).filter(Boolean);
  if (ids.length === 0) return { users: [] };
  const users = await context.client.from("users")
    .select("uid, name, photo_url, custom_id, active_frame_id")
    .in("uid", ids);
  const byId = new Map<string, Record<string, unknown>>();
  if (!users.error) {
    for (const user of (users.data ?? []) as Record<string, unknown>[]) {
      byId.set(boundedString(user.uid, MAX_UID_LENGTH), user);
    }
  }
  return {
    users: ids.map((id) => {
      const user = byId.get(id);
      return {
        uid: id,
        name: boundedString(user?.name, 160) || "عضو QuizSpace",
        photo_url: boundedString(user?.photo_url, MAX_PHOTO_LENGTH),
        custom_id: boundedString(user?.custom_id, 80),
        frame_id: boundedString(user?.active_frame_id, 100),
      };
    }),
  };
}

// --- Direct messages ------------------------------------------------------------

function dmMessageShape(row: Record<string, unknown>, appUid: string): Record<string, unknown> {
  const senderId = boundedString(row.sender_id, MAX_UID_LENGTH);
  return {
    id: row.id,
    sender_id: senderId,
    receiver_id: boundedString(row.receiver_id, MAX_UID_LENGTH),
    text: boundedString(row.text, 4000),
    is_read: row.is_read === true,
    is_mine: senderId === appUid,
    created_at: boundedString(row.created_at, 64) || null,
  };
}

async function loadDmThreads(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "dm_threads", 120, 60);
  const blocks = await blockSets(context, appUid);
  // The web derives threads client-side from the whole table; here the
  // newest 500 messages involving me are aggregated server-side instead.
  const result = await context.client
    .from("direct_messages")
    .select("id, sender_id, sender_name, receiver_id, receiver_name, text, is_read, created_at")
    .or(`sender_id.eq.${appUid},receiver_id.eq.${appUid}`)
    .order("created_at", { ascending: false })
    .order("id", { ascending: false })
    .limit(500);
  if (result.error) throw new Error("conflict");

  type Thread = {
    contactId: string;
    snapshotName: string;
    lastText: string;
    lastAt: string;
    lastMine: boolean;
    unread: number;
  };
  const threads = new Map<string, Thread>();
  for (const row of (result.data ?? []) as Record<string, unknown>[]) {
    const senderId = boundedString(row.sender_id, MAX_UID_LENGTH);
    const receiverId = boundedString(row.receiver_id, MAX_UID_LENGTH);
    const contactId = senderId === appUid ? receiverId : senderId;
    if (!contactId || contactId === appUid) continue;
    if (blocks.mine.has(contactId) || blocks.theirs.has(contactId)) continue;
    let thread = threads.get(contactId);
    if (!thread) {
      thread = {
        contactId,
        snapshotName: boundedString(
          senderId === appUid ? row.receiver_name : row.sender_name, 160,
        ),
        lastText: boundedString(row.text, 4000),
        lastAt: boundedString(row.created_at, 64),
        lastMine: senderId === appUid,
        unread: 0,
      };
      threads.set(contactId, thread);
    }
    if (receiverId === appUid && row.is_read !== true) thread.unread++;
  }

  const list = [...threads.values()];
  const users = list.length === 0
    ? { data: [], error: null }
    : await context.client.from("users")
      .select("uid, name, photo_url, custom_id, active_frame_id")
      .in("uid", list.map((thread) => thread.contactId));
  const byId = new Map<string, Record<string, unknown>>();
  if (!users.error) {
    for (const user of (users.data ?? []) as Record<string, unknown>[]) {
      byId.set(boundedString(user.uid, MAX_UID_LENGTH), user);
    }
  }
  // Web order: unread conversations float first, then most recent.
  list.sort((a, b) => {
    const unreadOrder = (b.unread > 0 ? 1 : 0) - (a.unread > 0 ? 1 : 0);
    if (unreadOrder !== 0) return unreadOrder;
    return b.lastAt.localeCompare(a.lastAt);
  });
  return {
    threads: list.slice(0, 100).map((thread) => {
      const user = byId.get(thread.contactId);
      return {
        contact_id: thread.contactId,
        contact_name: boundedString(user?.name, 160) || thread.snapshotName || "عضو QuizSpace",
        contact_photo_url: boundedString(user?.photo_url, MAX_PHOTO_LENGTH),
        contact_custom_id: boundedString(user?.custom_id, 80),
        contact_frame_id: boundedString(user?.active_frame_id, 100),
        last_text: thread.lastText,
        last_at: thread.lastAt || null,
        last_is_mine: thread.lastMine,
        unread_count: thread.unread,
      };
    }),
    unread_total: list.reduce((sum, thread) => sum + thread.unread, 0),
    blocks_available: blocks.available,
  };
}

async function loadDmMessages(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const contactId = boundedString(body.contact_id, MAX_UID_LENGTH);
  if (!SOCIAL_UID_PATTERN.test(contactId) || contactId === appUid) throw new Error("validation");
  await parityRateLimit(context, appUid, "dm_messages", 240, 60);
  const limit = socialLimit(body, 50, 100);
  const cursor = socialCursor(body);
  const [contact, blocks] = await Promise.all([
    socialUserRow(context, contactId),
    blockSets(context, appUid),
  ]);
  if (!contact) throw new Error("not_found");
  if (blocks.mine.has(contactId) || blocks.theirs.has(contactId)) {
    throw new Error("blocked");
  }
  let query = context.client
    .from("direct_messages")
    .select("id, sender_id, receiver_id, text, is_read, created_at")
    .or(
      `and(sender_id.eq.${appUid},receiver_id.eq.${contactId}),and(sender_id.eq.${contactId},receiver_id.eq.${appUid})`,
    );
  if (cursor) {
    query = query.or(
      `created_at.lt.${cursor.createdAt},and(created_at.eq.${cursor.createdAt},id.lt.${cursor.id})`,
    );
  }
  const result = await query
    .order("created_at", { ascending: false })
    .order("id", { ascending: false })
    .limit(limit + 1);
  if (result.error) throw new Error("conflict");
  const rows = (result.data ?? []) as Record<string, unknown>[];
  const page = rows.slice(0, limit);
  const oldest = page[page.length - 1];
  return {
    contact: {
      uid: contactId,
      name: boundedString(contact.name, 160) || "عضو QuizSpace",
      photo_url: boundedString(contact.photo_url, MAX_PHOTO_LENGTH),
      custom_id: boundedString(contact.custom_id, 80),
      frame_id: boundedString(contact.active_frame_id, 100),
    },
    // Newest page first from the query, oldest-first for the thread UI.
    messages: [...page].reverse().map((row) => dmMessageShape(row, appUid)),
    next_cursor: rows.length > limit && oldest
      ? { created_at: boundedString(oldest.created_at, 64), id: boundedString(oldest.id, 160) }
      : null,
  };
}

async function sendDm(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const receiverId = boundedString(body.receiver_id, MAX_UID_LENGTH);
  const text = boundedString(body.text, 4000);
  if (!SOCIAL_UID_PATTERN.test(receiverId) || receiverId === appUid || !text) throw new Error("validation");
  await parityRateLimit(context, appUid, "dm_send", 60, 3600);
  await parityRateLimit(
    context, appUid, `dm_send_pair_${receiverId.slice(0, 64)}`, 20, 3600,
  );
  const [actor, receiver, blocks] = await Promise.all([
    requireSocialWriter(context, appUid),
    socialUserRow(context, receiverId),
    blockSets(context, appUid),
  ]);
  if (!receiver) throw new Error("not_found");
  if (blocks.mine.has(receiverId) || blocks.theirs.has(receiverId)) {
    throw new Error("blocked");
  }
  const key = clientRequestKey(body);
  const id = key ? `msg-${key}` : `msg-${crypto.randomUUID()}`;
  const senderName = boundedString(actor.name, 160) || "عضو QuizSpace";
  const inserted = await context.client
    .from("direct_messages")
    .insert({
      id,
      sender_id: appUid,
      sender_name: senderName,
      receiver_id: receiverId,
      receiver_name: boundedString(receiver.name, 160) || "عضو QuizSpace",
      text,
      is_read: false,
    })
    .select("id, sender_id, receiver_id, text, is_read, created_at")
    .maybeSingle();
  if (inserted.error) {
    if (inserted.error.code === "23505" && key) {
      const existing = await context.client
        .from("direct_messages")
        .select("id, sender_id, receiver_id, text, is_read, created_at")
        .eq("id", id)
        .eq("sender_id", appUid)
        .maybeSingle();
      if (!existing.error && existing.data) {
        return { message: dmMessageShape(existing.data as Record<string, unknown>, appUid) };
      }
    }
    throw new Error("conflict");
  }

  // Inbox notification exactly as the web writes it (200-char preview),
  // plus the deep link the app inbox routes on. Best-effort: a failed
  // bell never unsends the message, and push stays its own pipeline.
  try {
    await context.client.from("notifications").insert({
      id: `notif-dm-${crypto.randomUUID()}`,
      user_id: receiverId,
      type: "direct_message",
      title: "رسالة مباشرة جديدة",
      body: `${senderName} أرسل لك رسالة: "${text.slice(0, 200)}"`,
      sender_name: senderName,
      link: "#/dashboard/messages",
      resource_type: "direct_message",
      resource_id: id,
      is_read: false,
    });
  } catch (_) {
    // The message already landed.
  }
  return { message: dmMessageShape(inserted.data as Record<string, unknown>, appUid) };
}

async function markDmRead(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const contactId = boundedString(body.contact_id, MAX_UID_LENGTH);
  if (!SOCIAL_UID_PATTERN.test(contactId) || contactId === appUid) throw new Error("validation");
  await parityRateLimit(context, appUid, "dm_mark_read", 240, 60);
  const updated = await context.client
    .from("direct_messages")
    .update({ is_read: true })
    .eq("receiver_id", appUid)
    .eq("sender_id", contactId)
    .eq("is_read", false)
    .select("id");
  if (updated.error) throw new Error("conflict");
  return { updated: updated.data?.length ?? 0 };
}

async function deleteDm(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const messageId = boundedString(body.message_id, 160);
  if (!SOCIAL_ID_PATTERN.test(messageId)) throw new Error("validation");
  await parityRateLimit(context, appUid, "dm_delete", 60, 3600);
  await requireSocialWriter(context, appUid);
  const deleted = await socialRpc(context, "delete_own_direct_message_for", {
    p_actor_uid: appUid,
    p_message_id: messageId,
  });
  // Not mine and not there read the same, so ids cannot be probed.
  if (deleted !== true) throw new Error("not_found");
  return { deleted: true, message_id: messageId };
}

async function loadDmUnreadCount(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "dm_unread_count", 120, 60);
  const blocks = await blockSets(context, appUid);
  const result = await context.client
    .from("direct_messages")
    .select("sender_id")
    .eq("receiver_id", appUid)
    .eq("is_read", false)
    .limit(1000);
  if (result.error) throw new Error("conflict");
  const unread = ((result.data ?? []) as Record<string, unknown>[])
    .map((row) => boundedString(row.sender_id, MAX_UID_LENGTH))
    .filter((senderId) => senderId && !blocks.mine.has(senderId) && !blocks.theirs.has(senderId))
    .length;
  return { unread_count: unread };
}


/// ---------------------------------------------------------------------------
/// Parity — admin on the phone: essay grading queue, payment approvals,
/// store cash orders, content reports, broadcast, maintenance toggle.
///
/// Every action re-verifies admin on the server from the uid resolved out
/// of the Firebase token (users.is_admin, or the super-admin uid the quiz
/// editor already honours) — the client never asserts its own role, and
/// the overview screen merely hides the door. Writes go through the
/// *_for wrappers in migration 20261214120000, whose bodies are the web
/// RPCs' own; until that migration lands they answer not_available and
/// the app says so instead of faking success. Reads come straight from
/// the tables the web reads, capped and shaped here: list rows never
/// carry a receipt image (admin_receipt fetches one, on demand).
/// Each mutation also writes a best-effort admin_action_log row; the
/// wrapper's own reviewed_by/reviewed_at columns are the durable record
/// when the log table is not there yet.
/// ---------------------------------------------------------------------------

const ADMIN_ID_PATTERN = /^[A-Za-z0-9_-]{1,256}$/;
const ADMIN_UUID_PATTERN =
  /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/;
/// Receipts are base64 data URLs in the row (the web's storage shape);
/// the billing pack caps uploads far below this, so anything bigger is
/// a legacy row the phone should not try to render.
const MAX_ADMIN_RECEIPT_CHARS = 3_000_000;

async function requireAdmin(
  context: ServiceContext,
  appUid: string,
): Promise<void> {
  const admin = await context.client
    .from("users").select("is_admin, is_suspended").eq("uid", appUid).limit(1);
  if (admin.error || admin.data?.length !== 1 ||
      admin.data[0].is_admin !== true || admin.data[0].is_suspended === true) {
    throw new Error("admin_required");
  }
}

/// One audit row per mutation, best-effort: a missing log table (the
/// migration is not applied yet) must not undo a review that landed.
async function adminAudit(
  context: ServiceContext,
  appUid: string,
  action: string,
  targetType: string,
  targetId: string,
  details: Record<string, unknown>,
): Promise<void> {
  try {
    await context.client.from("admin_action_log").insert({
      id: `adm-${crypto.randomUUID()}`,
      actor_uid: appUid,
      action,
      target_type: targetType,
      target_id: targetId,
      details,
    });
  } catch (_) {
    // The review itself is the record; the log is the courtesy copy.
  }
}

/// Calls one admin *_for wrapper and maps the database's own refusals to
/// the typed codes the app translates. A missing wrapper is
/// not_available (migration pending), never a silent fallback write.
async function adminRpc(
  context: ServiceContext,
  name: string,
  args: Record<string, unknown>,
): Promise<unknown> {
  const result = await context.client.rpc(name, args);
  if (!result.error) return result.data;
  if (rpcMissing(result.error)) throw new Error("not_available");
  const message = result.error.message ?? "";
  for (const code of [
    "not_admin",
    "validation",
    "not_found",
    "already_reviewed",
    "trial_cannot_replace_paid",
    "trial_already_used",
    "not_available",
  ]) {
    if (message.includes(code)) {
      throw new Error(code === "not_admin" ? "admin_required" : code);
    }
  }
  throw new Error("conflict");
}

function adminLimit(body: Record<string, unknown>, fallback: number): number {
  const requested = Number(body.limit);
  return Number.isInteger(requested)
    ? Math.min(Math.max(requested, 1), 50)
    : fallback;
}

async function adminUserNames(
  context: ServiceContext,
  uids: string[],
): Promise<Map<string, string>> {
  const names = new Map<string, string>();
  const unique = [...new Set(uids.filter(Boolean))].slice(0, 100);
  if (unique.length === 0) return names;
  const result = await context.client
    .from("users").select("uid, name").in("uid", unique);
  if (result.error) return names;
  for (const row of (result.data ?? []) as Record<string, unknown>[]) {
    names.set(
      boundedString(row.uid, MAX_UID_LENGTH),
      boundedString(row.name, 160),
    );
  }
  return names;
}

/// The four queue counters behind the overview entry cards. Each count
/// fails soft to null on its own (a missing content_reports table hides
/// its badge, not the whole panel).
async function loadAdminQueues(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await requireAdmin(context, appUid);
  await parityRateLimit(context, appUid, "admin_queues", 120, 60);
  const countOf = async (
    query: PromiseLike<{ count: number | null; error: unknown }>,
  ): Promise<number | null> => {
    try {
      const result = await query;
      return result.error ? null : (result.count ?? 0);
    } catch (_) {
      return null;
    }
  };
  const [essayMembers, essayGuests, payments, storeOrders, reports] =
    await Promise.all([
      countOf(context.client.from("completions")
        .select("id", { count: "exact", head: true })
        .eq("review_status", "pending_creator_review")),
      countOf(context.client.from("guest_quiz_attempts")
        .select("id", { count: "exact", head: true })
        .eq("review_status", "pending_creator_review")),
      countOf(context.client.from("premium_requests")
        .select("id", { count: "exact", head: true })
        .in("status", ["pending", "Pending", "PENDING"])),
      countOf(context.client.from("reward_store_orders")
        .select("id", { count: "exact", head: true })
        .eq("status", "pending")),
      countOf(context.client.from("content_reports")
        .select("id", { count: "exact", head: true })
        .eq("status", "open")),
    ]);
  return {
    queues: {
      essay_pending: essayMembers === null && essayGuests === null
        ? null
        : (essayMembers ?? 0) + (essayGuests ?? 0),
      payments_pending: payments,
      store_orders_pending: storeOrders,
      reports_open: reports,
    },
  };
}

// --- Essay grading queue -----------------------------------------------------

function essayAnswerCount(raw: unknown): number {
  if (!raw || typeof raw !== "object") return 0;
  const values = Array.isArray(raw) ? raw : Object.values(raw);
  return values.filter((value) =>
    (typeof value === "string" && value.trim().length > 0) ||
    (value !== null && typeof value === "object")
  ).length;
}

/// Pending essay attempts, members and guests together, newest first —
/// the web's get_pending_essay_reviews set, without shipping every
/// question and answer in the list rows.
async function loadAdminEssayQueue(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await requireAdmin(context, appUid);
  await parityRateLimit(context, appUid, "admin_essay_queue", 120, 60);
  const limit = adminLimit(body, 30);
  const columns =
    "id, quiz_id, score, total_questions, essay_answers, created_at, attempt_number";
  const [members, guests] = await Promise.all([
    context.client.from("completions")
      .select(`${columns}, taker_id, taker_name`)
      .eq("review_status", "pending_creator_review")
      .order("created_at", { ascending: false })
      .limit(limit),
    context.client.from("guest_quiz_attempts")
      .select(`${columns}, guest_id, guest_name`)
      .eq("review_status", "pending_creator_review")
      .order("created_at", { ascending: false })
      .limit(limit),
  ]);
  if (members.error && guests.error) throw new Error("conflict");
  const rows: Record<string, unknown>[] = [];
  for (const row of (members.data ?? []) as Record<string, unknown>[]) {
    rows.push({ ...row, taker_id: row.taker_id, taker_name: row.taker_name, is_guest: false });
  }
  for (const row of (guests.data ?? []) as Record<string, unknown>[]) {
    rows.push({ ...row, taker_id: row.guest_id, taker_name: row.guest_name, is_guest: true });
  }
  rows.sort((a, b) =>
    String(b.created_at ?? "").localeCompare(String(a.created_at ?? "")));
  const page = rows.slice(0, limit);
  const quizIds = [...new Set(page.map((row) =>
    boundedString(row.quiz_id, MAX_QUIZ_ID_LENGTH)).filter(Boolean))];
  const titles = new Map<string, string>();
  if (quizIds.length > 0) {
    const quizzes = await context.client
      .from("quizzes").select("id, title").in("id", quizIds);
    for (const quiz of (quizzes.data ?? []) as Record<string, unknown>[]) {
      titles.set(
        boundedString(quiz.id, MAX_QUIZ_ID_LENGTH),
        boundedString(quiz.title, 200),
      );
    }
  }
  return {
    attempts: page.map((row) => ({
      completion_id: boundedString(row.id, MAX_QUIZ_ID_LENGTH),
      quiz_id: boundedString(row.quiz_id, MAX_QUIZ_ID_LENGTH),
      quiz_title: titles.get(boundedString(row.quiz_id, MAX_QUIZ_ID_LENGTH)) ?? "",
      taker_id: boundedString(row.taker_id, MAX_UID_LENGTH),
      taker_name: boundedString(row.taker_name, 160) || "طالب",
      is_guest: row.is_guest === true,
      score: Number(row.score ?? 0),
      total_questions: Number(row.total_questions ?? 0),
      essay_count: essayAnswerCount(row.essay_answers),
      attempt_number: row.attempt_number == null
        ? null
        : Number(row.attempt_number),
      created_at: boundedString(row.created_at, 64) || null,
    })),
  };
}

/// One attempt opened for grading: each essay question, the student's
/// written answer, the model answer from the private key table when
/// there is one, and an AI verdict only if one was actually stored on
/// the answer (the web keeps AI verdicts in page state, so usually
/// there is none and the app must not invent one).
async function loadAdminEssayDetail(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await requireAdmin(context, appUid);
  await parityRateLimit(context, appUid, "admin_essay_detail", 120, 60);
  const completionId = boundedString(body.completion_id, MAX_QUIZ_ID_LENGTH);
  const isGuest = body.is_guest === true;
  if (!ADMIN_ID_PATTERN.test(completionId)) throw new Error("validation");
  const attempt = isGuest
    ? await context.client.from("guest_quiz_attempts")
      .select("id, quiz_id, guest_id, guest_name, score, total_questions, essay_answers, review_status, creator_feedback, created_at, attempt_number")
      .eq("id", completionId).maybeSingle()
    : await context.client.from("completions")
      .select("id, quiz_id, taker_id, taker_name, score, total_questions, essay_answers, review_status, creator_feedback, created_at, attempt_number")
      .eq("id", completionId).maybeSingle();
  if (attempt.error) throw new Error("conflict");
  if (!attempt.data) throw new Error("not_found");
  const row = attempt.data as Record<string, unknown>;
  const quizId = boundedString(row.quiz_id, MAX_QUIZ_ID_LENGTH);
  const quiz = await context.client
    .from("quizzes").select("id, title, questions").eq("id", quizId)
    .maybeSingle();
  if (quiz.error) throw new Error("conflict");
  if (!quiz.data) throw new Error("not_found");
  const quizRow = quiz.data as Record<string, unknown>;
  const questions = Array.isArray(quizRow.questions) ? quizRow.questions : [];
  const answers = row.essay_answers && typeof row.essay_answers === "object"
    ? row.essay_answers as Record<string, unknown>
    : {};
  const essayQuestions: Record<string, unknown>[] = [];
  for (let index = 0; index < questions.length; index++) {
    const question = questions[index];
    if (!question || typeof question !== "object") continue;
    const entry = question as Record<string, unknown>;
    if (boundedString(entry.type, 20) !== "essay") continue;
    const text = boundedString(entry.text, 4000);
    const rawAnswer = answers[String(index)] ??
      (Array.isArray(row.essay_answers) ? row.essay_answers[index] : undefined);
    let studentAnswer = "";
    let aiVerdict: Record<string, unknown> | null = null;
    if (typeof rawAnswer === "string") {
      studentAnswer = rawAnswer.slice(0, 20000);
    } else if (rawAnswer && typeof rawAnswer === "object") {
      const answerRow = rawAnswer as Record<string, unknown>;
      studentAnswer = boundedString(
        answerRow.text ?? answerRow.answer, 20000);
      const verdict = answerRow.ai_correct ?? answerRow.aiCorrect ??
        answerRow.correct ?? answerRow.verdict;
      const verdictFeedback = boundedString(
        answerRow.ai_feedback ?? answerRow.feedback, 2000);
      if (typeof verdict === "boolean" || verdictFeedback) {
        aiVerdict = {
          correct: typeof verdict === "boolean" ? verdict : null,
          feedback: verdictFeedback || null,
        };
      }
    }
    // The model answer lives in the private key table since the
    // cutover; essay_model_answer is its service-role reader. A quiz
    // without a stored model answer simply shows none.
    let modelAnswer = boundedString(entry.correctAnswer, 4000);
    if (!modelAnswer && text) {
      try {
        const model = await context.client.rpc("essay_model_answer", {
          p_quiz_id: quizId,
          p_question_text: text,
        });
        if (!model.error && typeof model.data === "string") {
          modelAnswer = model.data.slice(0, 4000);
        }
      } catch (_) {
        modelAnswer = "";
      }
    }
    essayQuestions.push({
      index,
      text,
      student_answer: studentAnswer,
      model_answer: modelAnswer || null,
      ai_verdict: aiVerdict,
    });
  }
  return {
    attempt: {
      completion_id: completionId,
      quiz_id: quizId,
      quiz_title: boundedString(quizRow.title, 200),
      taker_id: boundedString(isGuest ? row.guest_id : row.taker_id, MAX_UID_LENGTH),
      taker_name: boundedString(isGuest ? row.guest_name : row.taker_name, 160) || "طالب",
      is_guest: isGuest,
      score: Number(row.score ?? 0),
      total_questions: Number(row.total_questions ?? 0),
      review_status: boundedString(row.review_status, 40),
      creator_feedback: boundedString(row.creator_feedback, 2000),
      attempt_number: row.attempt_number == null
        ? null
        : Number(row.attempt_number),
      created_at: boundedString(row.created_at, 64) || null,
      questions: essayQuestions,
    },
  };
}

async function gradeAdminEssay(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await requireAdmin(context, appUid);
  await parityRateLimit(context, appUid, "admin_essay_grade", 60, 3600);
  const completionId = boundedString(body.completion_id, MAX_QUIZ_ID_LENGTH);
  const awarded = Number(body.awarded_score);
  const feedback = boundedString(body.feedback, 2000);
  if (!ADMIN_ID_PATTERN.test(completionId) ||
      !Number.isInteger(awarded) || awarded < 0 || awarded > 10000 ||
      typeof body.is_guest !== "boolean") {
    throw new Error("validation");
  }
  await adminRpc(context, "grade_quiz_essay_attempt_for", {
    p_actor_uid: appUid,
    p_completion_id: completionId,
    p_is_guest: body.is_guest,
    p_awarded_score: awarded,
    p_feedback: feedback,
  });
  await adminAudit(context, appUid, "essay_grade", "attempt", completionId, {
    is_guest: body.is_guest,
    awarded_score: awarded,
    has_feedback: feedback.length > 0,
  });
  return { graded: true, completion_id: completionId, awarded_score: awarded };
}

// --- Payment approvals -------------------------------------------------------

function trialDaysFromMarker(raw: unknown): number | null {
  const match = boundedString(raw, 64).match(/^TRIAL_OFFER_(7|14|30)_DAYS$/);
  return match ? Number(match[1]) : null;
}

function receiptKind(raw: unknown): string {
  const value = typeof raw === "string" ? raw.trim() : "";
  if (!value) return "none";
  if (/^TRIAL_OFFER_(7|14|30)_DAYS$/.test(value)) return "trial";
  if (value.startsWith("data:image/")) return "image";
  if (/^https?:\/\//.test(value)) return "url";
  return "other";
}

/// Pending premium requests in the web queue's own order, with the
/// plan's duration joined from subscription_plans. Receipt images stay
/// out of the list; has_receipt/receipt_kind say what admin_receipt
/// will return.
async function loadAdminPaymentsQueue(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await requireAdmin(context, appUid);
  await parityRateLimit(context, appUid, "admin_payments_queue", 120, 60);
  const limit = adminLimit(body, 30);
  const result = await context.client
    .from("premium_requests")
    .select("id, user_id, name, email, plan_id, plan_name, plan_price, amount, payment_method, payment_screenshot, status, created_at")
    .in("status", ["pending", "Pending", "PENDING"])
    .order("created_at", { ascending: false })
    .limit(limit);
  if (result.error) throw new Error("conflict");
  const rows = (result.data ?? []) as Record<string, unknown>[];
  const planIds = [...new Set(rows.map((row) =>
    boundedString(row.plan_id, 100)).filter(Boolean))];
  const durations = new Map<string, number>();
  if (planIds.length > 0) {
    const plans = await context.client
      .from("subscription_plans").select("id, duration_months")
      .in("id", planIds);
    for (const plan of (plans.data ?? []) as Record<string, unknown>[]) {
      const months = Number(plan.duration_months);
      if (Number.isFinite(months) && months > 0) {
        durations.set(boundedString(plan.id, 100), months);
      }
    }
  }
  return {
    requests: rows.map((row) => {
      const kind = receiptKind(row.payment_screenshot);
      return {
        id: boundedString(row.id, MAX_QUIZ_ID_LENGTH),
        user_id: boundedString(row.user_id, MAX_UID_LENGTH),
        name: boundedString(row.name, 160),
        email: boundedString(row.email, 320),
        plan_id: boundedString(row.plan_id, 100) || null,
        plan_name: boundedString(row.plan_name, 200),
        plan_price: row.plan_price == null ? null : Number(row.plan_price),
        amount: row.amount == null ? null : Number(row.amount),
        payment_method: boundedString(row.payment_method, 60) || null,
        status: boundedString(row.status, 40).toLowerCase(),
        trial_days: trialDaysFromMarker(row.payment_screenshot),
        duration_months:
          durations.get(boundedString(row.plan_id, 100)) ?? null,
        receipt_kind: kind,
        has_receipt: kind === "image" || kind === "url",
        created_at: boundedString(row.created_at, 64) || null,
      };
    }),
  };
}

async function reviewAdminPayment(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
  approve: boolean,
): Promise<Record<string, unknown>> {
  await requireAdmin(context, appUid);
  await parityRateLimit(
    context, appUid,
    approve ? "admin_payment_approve" : "admin_payment_reject", 60, 3600);
  const requestId = boundedString(body.request_id, MAX_QUIZ_ID_LENGTH);
  if (!ADMIN_ID_PATTERN.test(requestId)) throw new Error("validation");
  if (approve) {
    await adminRpc(context, "approve_premium_request_for", {
      p_actor_uid: appUid,
      p_request_id: requestId,
    });
  } else {
    const reason = boundedString(body.reason, 500);
    if (!reason) throw new Error("validation");
    await adminRpc(context, "reject_premium_request_for", {
      p_actor_uid: appUid,
      p_request_id: requestId,
      p_reason: reason,
    });
  }
  await adminAudit(
    context, appUid,
    approve ? "payment_approve" : "payment_reject",
    "premium_request", requestId, {});
  return { reviewed: true, request_id: requestId, status: approve ? "approved" : "rejected" };
}

// --- Store cash orders -------------------------------------------------------

async function loadAdminStoreOrdersQueue(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await requireAdmin(context, appUid);
  await parityRateLimit(context, appUid, "admin_store_orders_queue", 120, 60);
  const limit = adminLimit(body, 30);
  const result = await context.client
    .from("reward_store_orders")
    .select("id, user_id, item_id, amount_points, amount_egp, payment_method, payment_reference, receipt_url, status, notes, created_at")
    .eq("status", "pending")
    .order("created_at", { ascending: false })
    .limit(limit);
  if (result.error) throw new Error("conflict");
  const rows = (result.data ?? []) as Record<string, unknown>[];
  const itemIds = [...new Set(rows.map((row) =>
    boundedString(row.item_id, 100)).filter(Boolean))];
  const itemNames = new Map<string, string>();
  if (itemIds.length > 0) {
    const items = await context.client
      .from("reward_store_items").select("id, name, name_ar")
      .in("id", itemIds);
    for (const item of (items.data ?? []) as Record<string, unknown>[]) {
      itemNames.set(
        boundedString(item.id, 100),
        boundedString(item.name_ar, 200) || boundedString(item.name, 200),
      );
    }
  }
  const names = await adminUserNames(
    context, rows.map((row) => boundedString(row.user_id, MAX_UID_LENGTH)));
  return {
    orders: rows.map((row) => {
      const kind = receiptKind(row.receipt_url);
      const userId = boundedString(row.user_id, MAX_UID_LENGTH);
      return {
        id: boundedString(row.id, 64),
        user_id: userId,
        user_name: names.get(userId) ?? "",
        item_id: boundedString(row.item_id, 100),
        item_name: itemNames.get(boundedString(row.item_id, 100)) ?? "",
        amount_points: Number(row.amount_points ?? 0),
        amount_egp: Number(row.amount_egp ?? 0),
        payment_method: boundedString(row.payment_method, 60),
        payment_reference: boundedString(row.payment_reference, 200) || null,
        status: boundedString(row.status, 40),
        notes: boundedString(row.notes, 500),
        receipt_kind: kind,
        has_receipt: kind === "image" || kind === "url",
        created_at: boundedString(row.created_at, 64) || null,
      };
    }),
  };
}

async function reviewAdminStoreOrder(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await requireAdmin(context, appUid);
  await parityRateLimit(context, appUid, "admin_store_order_review", 60, 3600);
  const orderId = boundedString(body.order_id, 64);
  const status = boundedString(body.status, 20);
  const note = boundedString(body.note, 500);
  if (!ADMIN_UUID_PATTERN.test(orderId) ||
      !["approved", "rejected"].includes(status) ||
      (status === "rejected" && !note)) {
    throw new Error("validation");
  }
  const data = await adminRpc(context, "admin_review_reward_order_for", {
    p_actor_uid: appUid,
    p_order_id: orderId,
    p_status: status,
    p_note: note,
  });
  await adminAudit(context, appUid, "store_order_review", "reward_store_order",
    orderId, { status });
  const result = asObject(data);
  return {
    reviewed: true,
    order_id: orderId,
    status,
    points_added: result.points_added == null
      ? null
      : Number(result.points_added),
  };
}

/// One receipt image, fetched only when the admin opens it. The value
/// is whatever the row holds (data URL or https URL); anything else,
/// or an oversized legacy blob, is refused with a typed code.
async function loadAdminReceipt(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await requireAdmin(context, appUid);
  await parityRateLimit(context, appUid, "admin_receipt", 120, 60);
  const kind = boundedString(body.kind, 20);
  const id = boundedString(body.id, MAX_QUIZ_ID_LENGTH);
  if (!["premium", "store"].includes(kind) || !ADMIN_ID_PATTERN.test(id)) {
    throw new Error("validation");
  }
  const result = kind === "premium"
    ? await context.client.from("premium_requests")
      .select("payment_screenshot").eq("id", id).maybeSingle()
    : await context.client.from("reward_store_orders")
      .select("receipt_url").eq("id", id).maybeSingle();
  if (result.error) throw new Error("conflict");
  if (!result.data) throw new Error("not_found");
  const row = result.data as Record<string, unknown>;
  const raw = kind === "premium" ? row.payment_screenshot : row.receipt_url;
  const value = typeof raw === "string" ? raw.trim() : "";
  const receiptKindValue = receiptKind(value);
  if (receiptKindValue !== "image" && receiptKindValue !== "url") {
    throw new Error("not_found");
  }
  if (value.length > MAX_ADMIN_RECEIPT_CHARS) {
    throw new Error("receipt_too_large");
  }
  return { receipt: value, receipt_kind: receiptKindValue };
}

// --- Content reports ---------------------------------------------------------

/// Open reports with the target's own words beside them, so the admin
/// judges the content, not just the complaint. A missing table (the
/// community migration is not applied yet) is not_available.
async function loadAdminReportsQueue(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await requireAdmin(context, appUid);
  await parityRateLimit(context, appUid, "admin_reports_queue", 120, 60);
  const limit = adminLimit(body, 30);
  const result = await context.client
    .from("content_reports")
    .select("id, reporter_id, target_type, target_id, target_user_id, reason, details, status, created_at")
    .eq("status", "open")
    .order("created_at", { ascending: false })
    .limit(limit);
  if (result.error) {
    if (tableMissing(result.error)) throw new Error("not_available");
    throw new Error("conflict");
  }
  const rows = (result.data ?? []) as Record<string, unknown>[];
  const postIds = rows.filter((row) => row.target_type === "post")
    .map((row) => boundedString(row.target_id, 160));
  const messageIds = rows.filter((row) => row.target_type === "message")
    .map((row) => boundedString(row.target_id, 160));
  const postText = new Map<string, string>();
  const messageText = new Map<string, string>();
  if (postIds.length > 0) {
    const posts = await context.client
      .from("community_posts").select("id, text").in("id", postIds);
    for (const post of (posts.data ?? []) as Record<string, unknown>[]) {
      postText.set(boundedString(post.id, 160),
        boundedString(post.text, 2000));
    }
  }
  if (messageIds.length > 0) {
    const messages = await context.client
      .from("direct_messages").select("id, text").in("id", messageIds);
    for (const message of (messages.data ?? []) as Record<string, unknown>[]) {
      messageText.set(boundedString(message.id, 160),
        boundedString(message.text, 2000));
    }
  }
  const names = await adminUserNames(context, rows.flatMap((row) => [
    boundedString(row.reporter_id, MAX_UID_LENGTH),
    boundedString(row.target_user_id, MAX_UID_LENGTH),
  ]));
  return {
    reports: rows.map((row) => {
      const targetType = boundedString(row.target_type, 20);
      const targetId = boundedString(row.target_id, 160);
      const reporterId = boundedString(row.reporter_id, MAX_UID_LENGTH);
      const targetUserId = boundedString(row.target_user_id, MAX_UID_LENGTH);
      const contextText = targetType === "post"
        ? (postText.get(targetId) ?? null)
        : targetType === "message"
        ? (messageText.get(targetId) ?? null)
        : null;
      return {
        id: boundedString(row.id, MAX_QUIZ_ID_LENGTH),
        reporter_id: reporterId,
        reporter_name: names.get(reporterId) ?? "",
        target_type: targetType,
        target_id: targetId,
        target_user_id: targetUserId || null,
        target_user_name: names.get(targetUserId) ?? "",
        reason: boundedString(row.reason, 40),
        details: boundedString(row.details, 1000),
        status: boundedString(row.status, 40),
        // Null when the target is already gone; the report can still
        // be closed, and the app says the content no longer exists.
        target_text: contextText,
        target_exists: targetType === "user" ? true : contextText !== null,
        created_at: boundedString(row.created_at, 64) || null,
      };
    }),
  };
}

async function resolveAdminReport(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await requireAdmin(context, appUid);
  await parityRateLimit(context, appUid, "admin_report_resolve", 60, 3600);
  const reportId = boundedString(body.report_id, MAX_QUIZ_ID_LENGTH);
  const resolution = boundedString(body.resolution, 20);
  const note = boundedString(body.note, 500);
  if (!ADMIN_ID_PATTERN.test(reportId) ||
      !["reviewed", "dismissed"].includes(resolution) ||
      typeof body.delete_target !== "boolean") {
    throw new Error("validation");
  }
  const data = await adminRpc(context, "admin_resolve_content_report_for", {
    p_actor_uid: appUid,
    p_report_id: reportId,
    p_resolution: resolution,
    p_delete_target: body.delete_target,
    p_note: note,
  });
  await adminAudit(context, appUid, "report_resolve", "content_report",
    reportId, { resolution, delete_target: body.delete_target });
  const result = asObject(data);
  return {
    resolved: true,
    report_id: reportId,
    status: resolution,
    target_deleted: result.target_deleted === true,
  };
}

// --- Broadcast + maintenance -------------------------------------------------

/// The web RPC's exact contract: title + body to every member except
/// the sender. There is no narrower target on the web, so the phone
/// offers none — and the rate limit is tight because each send is a
/// row in every inbox on the platform.
async function broadcastAdminNotification(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await requireAdmin(context, appUid);
  const title = boundedString(body.title, 120);
  const text = boundedString(body.body, 800);
  if (!title || !text) throw new Error("validation");
  await parityRateLimit(context, appUid, "admin_broadcast", 5, 86400);
  const data = await adminRpc(
    context, "broadcast_platform_notification_for", {
      p_actor_uid: appUid,
      p_title: title,
      p_body: text,
    });
  const recipients = Number(data ?? 0);
  await adminAudit(context, appUid, "broadcast", "notification", "", {
    title,
    recipients,
  });
  return { sent: true, recipients };
}

async function loadAdminPlatformSettings(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await requireAdmin(context, appUid);
  await parityRateLimit(context, appUid, "admin_platform_settings", 120, 60);
  const result = await context.client
    .from("platform_settings")
    .select("maintenance_mode, allow_registrations, updated_at, updated_by")
    .eq("singleton", true)
    .maybeSingle();
  if (result.error) {
    if (tableMissing(result.error)) throw new Error("not_available");
    throw new Error("conflict");
  }
  const row = (result.data ?? {}) as Record<string, unknown>;
  return {
    settings: {
      maintenance_mode: row.maintenance_mode === true,
      allow_registrations: row.allow_registrations !== false,
      updated_at: boundedString(row.updated_at, 64) || null,
    },
  };
}

async function setAdminMaintenance(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await requireAdmin(context, appUid);
  await parityRateLimit(context, appUid, "admin_maintenance_set", 20, 3600);
  if (typeof body.maintenance_mode !== "boolean") {
    throw new Error("validation");
  }
  const data = await adminRpc(context, "update_platform_settings_for", {
    p_actor_uid: appUid,
    p_maintenance_mode: body.maintenance_mode,
    // Null keeps the registration gate exactly as the web left it.
    p_allow_registrations: null,
  });
  await adminAudit(context, appUid, "maintenance_set", "platform_settings",
    "", { maintenance_mode: body.maintenance_mode });
  const row = asObject(data);
  return {
    settings: {
      maintenance_mode: row.maintenance_mode === true,
      allow_registrations: row.allow_registrations !== false,
      updated_at: boundedString(row.updated_at, 64) || null,
    },
  };
}

// --- Parity Depth-2: creator cover, question rating, error bank, smart
// review, verification badges --------------------------------------------
// Every action is uid-scoped (the actor is the verified identity, never a
// body value), validated, rate-limited, and answers with the typed codes
// the app translates to Arabic. Missing migrations answer not_available.

/// A signed upload slot for one quiz cover, mirroring profile images: the
/// avatars bucket, the caller's own covers/quiz-<uid>-… prefix, the cover
/// size cap. The quiz row points at the public URL only on create/update,
/// and only after validatedQuizCoverUrl re-checks the prefix there.
async function quizCoverUploadUrl(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "quiz_cover_upload_url", 30, 3600);
  const mimeType = boundedString(body.mime_type, 120).toLowerCase();
  const extension = PROFILE_IMAGE_MIME_TYPES.get(mimeType);
  if (!extension) throw new Error("unsupported_profile_image_type");
  const byteSize = Number(body.byte_size);
  if (!Number.isInteger(byteSize) || byteSize <= 0 || byteSize > MAX_COVER_BYTES) {
    throw new Error("profile_image_too_large");
  }
  const path = `covers/quiz-${appUid}-${Date.now()}.${extension}`;
  const signed = await context.client.storage
    .from(PROFILE_IMAGE_BUCKET)
    .createSignedUploadUrl(path);
  if (signed.error || !signed.data) throw new Error("upload_url_failed");
  return {
    path,
    signed_url: signed.data.signedUrl,
    public_url: `${context.supabaseUrl}/storage/v1/object/public/${PROFILE_IMAGE_BUCKET}/${path}`,
    bucket: PROFILE_IMAGE_BUCKET,
    max_bytes: MAX_COVER_BYTES,
  };
}

/// The quiz row a rating/error-bank write may touch, with its questions
/// stripped of keys. Existence is checked server-side; the client never
/// supplies the title or text that gets stored.
async function loadQuizForRating(
  context: ServiceContext,
  quizId: string,
): Promise<Record<string, unknown>> {
  const result = await context.client
    .from("quizzes")
    .select("id, title, questions")
    .eq("id", quizId)
    .limit(1);
  if (result.error) throw new Error("conflict");
  const quiz = result.data?.[0] as Record<string, unknown> | undefined;
  if (!quiz) throw new Error("not_found");
  return quiz;
}

function questionAt(
  quiz: Record<string, unknown>,
  questionId: string,
): Record<string, unknown> | null {
  const questions = Array.isArray(quiz.questions) ? quiz.questions : [];
  for (const raw of questions) {
    if (!raw || typeof raw !== "object" || Array.isArray(raw)) continue;
    const question = raw as Record<string, unknown>;
    if (boundedString(question.id, 200) === questionId) return question;
  }
  return null;
}

/// Like/dislike one question, the web's question_ratings row. The id and
/// the stored title/text are the server's; the actor is forced.
async function rateQuestion(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "question_rate", 120, 3600);
  const quizId = boundedString(body.quiz_id, MAX_QUIZ_ID_LENGTH);
  const questionId = boundedString(body.question_id, 200);
  const rating = boundedString(body.rating, 16).toLowerCase();
  if (!quizId || !questionId || (rating !== "like" && rating !== "dislike")) {
    throw new Error("validation");
  }
  const quiz = await loadQuizForRating(context, quizId);
  const question = questionAt(quiz, questionId);
  if (!question) throw new Error("not_found");
  const upserted = await context.client.from("question_ratings").upsert({
    id: `${appUid}_${quizId}_${questionId}`,
    user_id: appUid,
    quiz_id: quizId,
    quiz_title: boundedString(quiz.title, 160),
    question_id: questionId,
    question_text: boundedString(question.text ?? question.question, MAX_QUESTION_LENGTH),
    rating_value: rating,
  }, { onConflict: "user_id,quiz_id,question_id" })
    .select("quiz_id, question_id, rating_value")
    .limit(1);
  if (upserted.error || upserted.data?.length !== 1) throw new Error("conflict");
  return { rating: upserted.data[0] };
}

async function myQuestionRatings(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "question_ratings_mine", 120, 60);
  const quizId = boundedString(body.quiz_id, MAX_QUIZ_ID_LENGTH);
  let query = context.client
    .from("question_ratings")
    .select("quiz_id, question_id, rating_value")
    .eq("user_id", appUid)
    .limit(500);
  if (quizId) query = query.eq("quiz_id", quizId);
  const result = await query;
  if (result.error) throw new Error("conflict");
  return { ratings: result.data ?? [] };
}

/// Wrong objective answers from a just-stored attempt land in the error
/// bank, the same rows the web writes from QuizResolver. The correct
/// answers come from the review wrapper (private keys, released because
/// the attempt exists); the question JSON stored carries no key beyond
/// the correct_answer column the web itself stores.
async function recordErrorBankAfterSubmit(
  context: ServiceContext,
  appUid: string,
  quiz: Record<string, unknown>,
  answers: Array<number | null>,
): Promise<void> {
  const quizId = boundedString(quiz.id, MAX_QUIZ_ID_LENGTH);
  const questions = Array.isArray(quiz.questions) ? quiz.questions : [];
  if (!quizId || questions.length === 0) return;
  const review = await context.client.rpc("get_quiz_review_for", {
    p_actor_uid: appUid,
    p_quiz_id: quizId,
    p_attempt_id: null,
  });
  if (review.error) return; // migration not applied yet: fail soft
  const rows = asRows((review.data as Record<string, unknown> | null)?.questions);
  const byPosition = new Map<number, Record<string, unknown>>();
  for (const row of rows) {
    const position = Number(row.position);
    if (Number.isInteger(position)) byPosition.set(position - 1, row);
  }
  for (let index = 0; index < questions.length; index++) {
    const raw = questions[index];
    if (!raw || typeof raw !== "object" || Array.isArray(raw)) continue;
    const question = raw as Record<string, unknown>;
    if (boundedString(question.type, 16).toLowerCase() === "essay") continue;
    const key = byPosition.get(index);
    const correctIndex = Number(key?.correct_index);
    if (!key || !Number.isInteger(correctIndex) || correctIndex < 0) continue;
    const picked = answers[index];
    if (picked === correctIndex) {
      // A question answered right this time resolves its bank row, the
      // web's resolve-on-retry behaviour.
      const questionId = boundedString(question.id, 200);
      if (questionId) {
        await context.client.from("quiz_error_bank")
          .update({ resolved_at: new Date().toISOString() })
          .eq("user_id", appUid).eq("quiz_id", quizId).eq("question_id", questionId)
          .is("resolved_at", null);
      }
      continue;
    }
    const options = Array.isArray(question.options)
      ? question.options.map((item) => boundedString(item, MAX_OPTION_LENGTH))
      : [];
    const questionId = boundedString(question.id, 200) || `pos-${index + 1}`;
    await context.client.rpc("error_bank_upsert_for", {
      p_actor_uid: appUid,
      p_quiz_id: quizId,
      p_quiz_title: boundedString(quiz.title, 160),
      p_question_id: questionId,
      p_question: {
        id: questionId,
        type: boundedString(question.type, 16) || "mcq",
        text: boundedString(question.text ?? question.question, MAX_QUESTION_LENGTH),
        options,
      },
      p_user_answer: picked === null || picked === undefined ? "" : (options[picked] ?? ""),
      p_correct_answer: boundedString(key.correct_answer, MAX_OPTION_LENGTH)
        || (options[correctIndex] ?? ""),
    });
  }
}

async function loadErrorBank(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "error_bank_list", 120, 60);
  const includeResolved = body.include_resolved === true;
  let query = context.client
    .from("quiz_error_bank")
    .select("id, quiz_id, quiz_title, question_id, question, user_answer, correct_answer, mistake_count, last_attempted_at, resolved_at")
    .eq("user_id", appUid)
    .order("last_attempted_at", { ascending: false })
    .limit(200);
  if (!includeResolved) query = query.is("resolved_at", null);
  const result = await query;
  if (result.error) {
    // Pre-migration the user_id column is uuid: a text uid read errors,
    // and the section simply is not available yet.
    throw new Error("not_available");
  }
  return { items: result.data ?? [] };
}

async function resolveErrorBankItem(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "error_bank_resolve", 120, 3600);
  const id = boundedString(body.id, 64);
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id)) {
    throw new Error("validation");
  }
  const data = await rpcFor(context, "error_bank_resolve_for", {
    p_actor_uid: appUid,
    p_id: id,
  });
  return { resolved: data === true };
}

async function clearResolvedErrorBank(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "error_bank_clear_resolved", 30, 3600);
  const data = await rpcFor(context, "error_bank_clear_resolved_for", {
    p_actor_uid: appUid,
  });
  return { cleared: Number(data ?? 0) };
}

/// Weakest topics + the 28-day improvement read, the web SmartReviewPanel
/// payloads through their *_for wrappers.
async function loadSmartReview(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "smart_review", 120, 60);
  const [cards, improvement] = await Promise.all([
    rpcFor(context, "get_smart_review_cards_for", { p_actor_uid: appUid }),
    rpcFor(context, "get_personal_learning_improvement_for", { p_actor_uid: appUid }),
  ]);
  return {
    smart_review: asObject(cards),
    improvement: asObject(improvement),
  };
}

/// Verification badges the account may wear. The web picker is paid-gated
/// («اشترك في باقة مدفوعة لفتح شارات التوثيق»); eligibility is decided
/// here from the account row, and the catalog is the active rows only.
async function badgeEligible(
  context: ServiceContext,
  appUid: string,
): Promise<{ eligible: boolean; activeBadgeId: string }> {
  // The badge is a paid perk, so it is read from the one server answer for what this account may do -
  // membership_entitlements - and never recomputed here. A founder keeps it, an account whose
  // subscription has ended loses it, and an admin support grant keeps it, all decided in the database.
  const [entitlement, result] = await Promise.all([
    context.client.rpc("my_entitlements_for", { p_actor_uid: appUid }),
    context.client.from("users").select("is_admin, active_verification_badge_id").eq("uid", appUid).limit(1),
  ]);
  if (result.error || result.data?.length !== 1) throw new Error("conflict");
  if (entitlement.error) throw new Error("conflict");
  const row = result.data[0] as Record<string, unknown>;
  const entitled = (entitlement.data as Record<string, unknown> | null)?.verification_badge === true;
  return {
    eligible: entitled || row.is_admin === true,
    activeBadgeId: boundedString(row.active_verification_badge_id, 64),
  };
}

async function loadVerificationBadges(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "verification_badges", 120, 60);
  const { eligible, activeBadgeId } = await badgeEligible(context, appUid);
  const result = await context.client
    .from("verification_badges")
    .select("id, name, name_ar, image_url, description, description_ar, sort_order")
    .eq("is_active", true)
    .order("sort_order", { ascending: true })
    .limit(50);
  if (result.error) throw new Error("not_available");
  return {
    eligible,
    active_badge_id: activeBadgeId || null,
    badges: eligible ? (result.data ?? []) : [],
  };
}

async function setVerificationBadge(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "verification_badge_set", 60, 3600);
  const raw = body.badge_id;
  const badgeId = raw === null || raw === "" ? null : boundedString(raw, 64);
  if (badgeId !== null
    && !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(badgeId)) {
    throw new Error("validation");
  }
  if (badgeId !== null) {
    const { eligible } = await badgeEligible(context, appUid);
    if (!eligible) throw new Error("forbidden");
  }
  const data = await rpcFor(context, "set_active_verification_badge_for", {
    p_actor_uid: appUid,
    p_badge_id: badgeId,
  });
  if (data !== true) throw new Error("conflict");
  return { active_badge_id: badgeId };
}


// --- Parity Depth-3A: Cosmo depth, mock exam, knowledge duel, analytics ---
//
// Cosmo conversations/memory, the duel tables and the analytics reads all
// live in tables that already exist; the app reaches them here through the
// service role with the uid resolved from the verified Firebase token, the
// same door cosmo_history/cosmo_append_turn already use. Every query is
// uid-scoped in this file — RLS cannot help a service-role client, so the
// scoping is the security boundary and is never delegated to the payload.
// The mock exam is the one piece that needs new server state (the dealt
// questions must be scored where the keys live); its two RPCs ship in
// 20261214140000 and a missing RPC answers not_available until the owner
// applies it.

const COSMO_CONVERSATION_ID = /^[A-Za-z0-9][A-Za-z0-9_-]{0,119}$/;
const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function cosmoConversationShape(row: Record<string, unknown>): Record<string, unknown> {
  return {
    id: boundedString(row.id, 120),
    title: boundedString(row.title, 200) || "محادثة جديدة",
    title_source: boundedString(row.title_source, 16) || "default",
    archived_at: row.archived_at ?? null,
    last_message_at: row.last_message_at ?? null,
    created_at: row.created_at ?? null,
    updated_at: row.updated_at ?? null,
  };
}

/// The member's conversations, newest first — the web sidebar's list
/// (getAIChatConversations), archived ones included so the app can show
/// its archive section; deleted ones never leave the server.
async function loadCosmoConversations(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "cosmo_conversations", 120, 60);
  const result = await context.client
    .from("cosmo_conversations")
    .select("id, title, title_source, archived_at, last_message_at, created_at, updated_at")
    .eq("user_id", appUid)
    .is("deleted_at", null)
    .order("updated_at", { ascending: false })
    .limit(100);
  if (result.error) throw new Error("not_available");
  return {
    conversations: ((result.data ?? []) as Record<string, unknown>[])
      .map(cosmoConversationShape),
  };
}

async function createCosmoConversation(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "cosmo_conversation_create", 60, 3600);
  const title = boundedString(body.title, 120);
  const id = `conv-${crypto.randomUUID().replace(/-/g, "")}`;
  const result = await context.client
    .from("cosmo_conversations")
    .insert({
      id,
      user_id: appUid,
      title: title || "محادثة جديدة",
      title_source: title ? "user" : "default",
    })
    .select("id, title, title_source, archived_at, last_message_at, created_at, updated_at")
    .single();
  if (result.error || !result.data) throw new Error("not_available");
  return { conversation: cosmoConversationShape(result.data as Record<string, unknown>) };
}

/// One conversation the caller owns, or a typed refusal. Rename/archive/
/// delete all pass through here so a foreign id can never be touched.
async function ownCosmoConversation(
  context: ServiceContext,
  appUid: string,
  rawId: unknown,
): Promise<string> {
  const id = boundedString(rawId, 120);
  if (!COSMO_CONVERSATION_ID.test(id)) throw new Error("validation");
  const result = await context.client
    .from("cosmo_conversations")
    .select("id")
    .eq("id", id)
    .eq("user_id", appUid)
    .is("deleted_at", null)
    .maybeSingle();
  if (result.error) throw new Error("not_available");
  if (!result.data) throw new Error("conversation_not_found");
  return id;
}

async function renameCosmoConversation(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "cosmo_conversation_rename", 120, 3600);
  const id = await ownCosmoConversation(context, appUid, body.id);
  const title = boundedString(body.title, 120);
  if (!title) throw new Error("validation");
  const result = await context.client
    .from("cosmo_conversations")
    .update({ title, title_source: "user", updated_at: new Date().toISOString() })
    .eq("id", id)
    .eq("user_id", appUid)
    .is("deleted_at", null);
  if (result.error) throw new Error("not_available");
  return { ok: true, id, title };
}

async function archiveCosmoConversation(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "cosmo_conversation_archive", 120, 3600);
  const id = await ownCosmoConversation(context, appUid, body.id);
  const archived = body.archived === true;
  const result = await context.client
    .from("cosmo_conversations")
    .update({ archived_at: archived ? new Date().toISOString() : null })
    .eq("id", id)
    .eq("user_id", appUid)
    .is("deleted_at", null);
  if (result.error) throw new Error("not_available");
  return { ok: true, id, archived };
}

async function deleteCosmoConversation(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "cosmo_conversation_delete", 60, 3600);
  const id = await ownCosmoConversation(context, appUid, body.id);
  // Soft delete, exactly like the web: the row stays, the list drops it.
  const result = await context.client
    .from("cosmo_conversations")
    .update({ deleted_at: new Date().toISOString() })
    .eq("id", id)
    .eq("user_id", appUid)
    .is("deleted_at", null);
  if (result.error) throw new Error("not_available");
  return { ok: true, id };
}

/// A message's metadata is kept only when it is a plain object that fits the database's 48 KB cap.
/// Anything else is dropped: a card that cannot be stored must never stop the message being saved.
function keepMessageMetadata(value: unknown): Record<string, unknown> | undefined {
  if (value === null || typeof value !== "object" || Array.isArray(value)) return undefined;
  try {
    if (JSON.stringify(value).length > 48000) return undefined;
  } catch {
    return undefined;
  }
  return value as Record<string, unknown>;
}

/// One named conversation's messages. The unnamed read keeps the old
/// cosmo_history_for behaviour (newest conversation); a named one must be
/// the caller's own, and its messages come back in the order they were
/// said, oldest first, capped like the site's 200.
async function loadCosmoConversationHistory(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown> | null> {
  const rawId = boundedString(body.conversation_id, 120);
  if (!rawId) return null;
  await parityRateLimit(context, appUid, "cosmo_history", 240, 60);
  const id = await ownCosmoConversation(context, appUid, rawId);
  const requested = Number(body.limit);
  const limit = Number.isInteger(requested)
    ? Math.min(Math.max(requested, 1), 500)
    : 200;
  const result = await context.client
    .from("cosmo_messages")
    .select("role, text, had_image, created_at, metadata")
    .eq("user_id", appUid)
    .eq("conversation_id", id)
    .neq("status", "deleted")
    .order("created_at", { ascending: false })
    .limit(limit);
  if (result.error) throw new Error("not_available");
  const messages = ((result.data ?? []) as Record<string, unknown>[])
    .slice()
    .reverse();
  return { conversation_id: id, messages };
}

/// Search inside the member's own Cosmo messages. The web runs
/// search_cosmo_content (tsquery, auth.uid()); the app cannot call it, so
/// the same rows are matched here by substring with the LIKE wildcards in
/// the query escaped — a member searching for "100%" searches for that
/// text, not for everything. Snippets are cut around the first hit.
async function searchCosmoContent(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "cosmo_search", 60, 60);
  const query = boundedString(body.query, 200);
  if (query.length < 2) throw new Error("validation");
  const requested = Number(body.limit);
  const limit = Number.isInteger(requested)
    ? Math.min(Math.max(requested, 1), 100)
    : 30;
  const result = await context.client
    .from("cosmo_messages")
    .select("id, conversation_id, role, text, created_at")
    .eq("user_id", appUid)
    .neq("status", "deleted")
    .ilike("text", `%${escapeLike(query)}%`)
    .order("created_at", { ascending: false })
    .limit(limit);
  if (result.error) throw new Error("not_available");
  const rows = (result.data ?? []) as Record<string, unknown>[];
  const conversationIds = [...new Set(
    rows.map((row) => boundedString(row.conversation_id, 120)).filter(Boolean),
  )];
  const titles = new Map<string, string>();
  if (conversationIds.length > 0) {
    const conversations = await context.client
      .from("cosmo_conversations")
      .select("id, title")
      .eq("user_id", appUid)
      .is("deleted_at", null)
      .in("id", conversationIds);
    for (const row of (conversations.data ?? []) as Record<string, unknown>[]) {
      titles.set(boundedString(row.id, 120), boundedString(row.title, 200));
    }
  }
  const needle = query.toLowerCase();
  return {
    results: rows
      .filter((row) => titles.has(boundedString(row.conversation_id, 120)))
      .map((row) => {
        const text = typeof row.text === "string" ? row.text : "";
        const at = text.toLowerCase().indexOf(needle);
        const start = at > 60 ? at - 60 : 0;
        const snippet = text.slice(start, start + 180).replace(/\s+/g, " ").trim();
        return {
          result_id: boundedString(row.id, 120),
          conversation_id: boundedString(row.conversation_id, 120),
          title: titles.get(boundedString(row.conversation_id, 120)) || "محادثة",
          snippet: `${start > 0 ? "…" : ""}${snippet}`,
          created_at: row.created_at ?? null,
        };
      }),
  };
}

function cosmoMemorySettingsShape(
  row: Record<string, unknown> | null,
): Record<string, unknown> {
  // The web defaults (getCosmoMemorySettings): memory off until the member
  // turns it on, sensitive capture off-limits until they say otherwise.
  if (!row) {
    return {
      enabled: false,
      auto_capture_enabled: false,
      sensitive_capture_disabled: true,
      retention_days: null,
      updated_at: null,
    };
  }
  return {
    enabled: row.enabled === true,
    auto_capture_enabled: row.auto_capture_enabled === true,
    sensitive_capture_disabled: row.sensitive_capture_disabled !== false,
    retention_days: row.retention_days == null ? null : Number(row.retention_days),
    updated_at: row.updated_at ?? null,
  };
}

async function loadCosmoMemorySettings(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "cosmo_memory_settings_get", 120, 60);
  const result = await context.client
    .from("cosmo_memory_settings")
    .select("enabled, auto_capture_enabled, sensitive_capture_disabled, retention_days, updated_at")
    .eq("user_id", appUid)
    .maybeSingle();
  if (result.error) throw new Error("not_available");
  return { settings: cosmoMemorySettingsShape(result.data as Record<string, unknown> | null) };
}

async function saveCosmoMemorySettings(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "cosmo_memory_settings_set", 60, 3600);
  const retention = body.retention_days;
  let retentionDays: number | null = null;
  if (retention !== null && retention !== undefined) {
    const parsed = Number(retention);
    if (!Number.isInteger(parsed) || parsed < 1 || parsed > 3650) {
      throw new Error("validation");
    }
    retentionDays = parsed;
  }
  const result = await context.client
    .from("cosmo_memory_settings")
    .upsert({
      user_id: appUid,
      enabled: body.enabled === true,
      auto_capture_enabled: body.auto_capture_enabled === true,
      sensitive_capture_disabled: body.sensitive_capture_disabled !== false,
      retention_days: retentionDays,
      updated_at: new Date().toISOString(),
    }, { onConflict: "user_id" })
    .select("enabled, auto_capture_enabled, sensitive_capture_disabled, retention_days, updated_at")
    .single();
  if (result.error || !result.data) throw new Error("not_available");
  return { settings: cosmoMemorySettingsShape(result.data as Record<string, unknown>) };
}

async function loadCosmoMemoryItems(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "cosmo_memory_items", 120, 60);
  const result = await context.client
    .from("cosmo_memory_items")
    .select("id, category, content, confidence, created_at, updated_at")
    .eq("user_id", appUid)
    .eq("status", "active")
    .order("updated_at", { ascending: false })
    .limit(100);
  if (result.error) throw new Error("not_available");
  return {
    items: ((result.data ?? []) as Record<string, unknown>[]).map((row) => ({
      id: boundedString(row.id, 64),
      category: boundedString(row.category, 32) || "custom",
      content: boundedString(row.content, 2000),
      confidence: row.confidence == null ? null : Number(row.confidence),
      created_at: row.created_at ?? null,
      updated_at: row.updated_at ?? null,
    })),
  };
}

async function deleteCosmoMemoryItem(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "cosmo_memory_item_delete", 120, 3600);
  const id = boundedString(body.id, 64);
  if (!UUID_PATTERN.test(id)) throw new Error("validation");
  const result = await context.client
    .from("cosmo_memory_items")
    .update({ status: "deleted", deleted_at: new Date().toISOString() })
    .eq("id", id)
    .eq("user_id", appUid)
    .eq("status", "active")
    .select("id");
  if (result.error) throw new Error("not_available");
  if (!Array.isArray(result.data) || result.data.length === 0) {
    throw new Error("not_found");
  }
  return { ok: true, id };
}

// --- Mock exam ---------------------------------------------------------------
//
// Subjects are counted here from the public pool's categories (the web's
// listSubjects); the exam itself is dealt and scored by the Depth-3A RPCs
// so no key reaches the phone before the finish. A missing RPC is
// not_available: the screen says the exam is still being switched on.

async function loadMockExamSubjects(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "mock_exam_subjects", 60, 60);
  const result = await context.client
    .from("quizzes")
    .select("id, category, questions, distribution_routing")
    .eq("distribution_routing", "public")
    .eq("visibility", "public")
    .is("classroom_id", null)
    .order("created_at", { ascending: false })
    .limit(500);
  if (result.error) throw new Error("not_available");
  const bySubject = new Map<string, { quizzes: Set<string>; seen: Set<string> }>();
  const allSeen = new Set<string>();
  let allQuestions = 0;
  for (const quiz of (result.data ?? []) as Record<string, unknown>[]) {
    const quizId = boundedString(quiz.id, MAX_QUIZ_ID_LENGTH);
    if (!quizId || quizId.startsWith("daily-")) continue;
    const subject = boundedString(quiz.category, MAX_CATEGORY_LENGTH) || "__none__";
    const bucket = bySubject.get(subject) ?? { quizzes: new Set(), seen: new Set() };
    bySubject.set(subject, bucket);
    const questions = Array.isArray(quiz.questions) ? quiz.questions : [];
    for (const raw of questions) {
      if (!raw || typeof raw !== "object" || Array.isArray(raw)) continue;
      const question = raw as Record<string, unknown>;
      const type = boundedString(question.type, 16).toLowerCase() || "mcq";
      if (type !== "mcq" && type !== "tf") continue;
      const text = boundedString(question.text ?? question.question, MAX_QUESTION_LENGTH);
      const options = Array.isArray(question.options) ? question.options : [];
      if (!text || options.length < 2 || options.length > 8) continue;
      const fingerprint = text.replace(/\s+/g, " ").trim().toLowerCase();
      if (!bucket.seen.has(fingerprint)) {
        bucket.seen.add(fingerprint);
        bucket.quizzes.add(quizId);
      }
      if (!allSeen.has(fingerprint)) {
        allSeen.add(fingerprint);
        allQuestions++;
      }
    }
  }
  const subjects = [...bySubject.entries()]
    .map(([subject, bucket]) => ({
      subject,
      quiz_count: bucket.quizzes.size,
      question_count: bucket.seen.size,
    }))
    .filter((entry) => entry.question_count > 0)
    .sort((a, b) => b.question_count - a.question_count)
    .slice(0, 60);
  return { subjects, all_question_count: allQuestions };
}

async function startMockExam(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "mock_exam_start", 30, 3600);
  const subject = boundedString(body.subject, MAX_CATEGORY_LENGTH) || "__all__";
  const count = Number(body.count);
  if (!Number.isInteger(count) || count < 1 || count > 100) {
    throw new Error("validation");
  }
  const data = asObject(await rpcFor(context, "mock_exam_start_for", {
    p_actor_uid: appUid,
    p_subject: subject,
    p_count: count,
  }).catch((error: unknown) => {
    if (rpcRefusal(error).includes("mock_pool_empty")) {
      throw new Error("mock_pool_empty");
    }
    throw error;
  }));
  const questions = Array.isArray(data.questions) ? data.questions : [];
  if (!boundedString(data.session_id, 64) || questions.length === 0) {
    throw new Error("mock_pool_empty");
  }
  return {
    session_id: boundedString(data.session_id, 64),
    subject: boundedString(data.subject, MAX_CATEGORY_LENGTH) || subject,
    questions,
  };
}

async function scoreMockExam(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "mock_exam_score", 30, 3600);
  const sessionId = boundedString(body.session_id, 64);
  if (!UUID_PATTERN.test(sessionId)) throw new Error("validation");
  const rawAnswers = Array.isArray(body.answers) ? body.answers : null;
  if (!rawAnswers || rawAnswers.length > 100) throw new Error("validation");
  const answers = rawAnswers.map((value) => {
    const picked = Number(value);
    return Number.isInteger(picked) && picked >= 0 && picked <= 7 ? picked : -1;
  });
  const data = asObject(await rpcFor(context, "mock_exam_score_for", {
    p_actor_uid: appUid,
    p_session_id: sessionId,
    p_answers: answers,
  }).catch((error: unknown) => {
    const refusal = rpcRefusal(error);
    if (refusal.includes("mock_session_not_found")) throw new Error("not_found");
    if (refusal.includes("mock_session_scored")) throw new Error("mock_already_scored");
    if (refusal.includes("mock_session_expired")) throw new Error("mock_expired");
    throw error;
  }));
  return { result: data };
}

// --- Knowledge duel (private 1v1) --------------------------------------------
//
// The web contract (create/join by 8-char code, 5 rounds, server-scored,
// result only when both finish) over the existing knowledge_duel_* tables.
// The web RPCs key off auth.uid(); the app arrives with a Firebase token,
// so the same rules are enforced here against the resolved uid: creator
// cannot join their own duel, 3 creations per rolling day, 15-minute
// expiry, answers in sequence, the opponent's score hidden until the duel
// completes. There is no fake opponent: waiting is waiting.

const DUEL_CODE_PATTERN = /^[A-Z0-9]{8}$/;

function duelInviteCode(): string {
  const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  const bytes = crypto.getRandomValues(new Uint8Array(8));
  return [...bytes].map((byte) => alphabet[byte % alphabet.length]).join("");
}

async function expireDuelIfDue(
  context: ServiceContext,
  duel: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const status = boundedString(duel.status, 16);
  const expiresAt = Date.parse(String(duel.expires_at ?? ""));
  if ((status === "waiting" || status === "active")
    && Number.isFinite(expiresAt) && expiresAt <= Date.now()) {
    await context.client
      .from("knowledge_duels")
      .update({ status: "expired", updated_at: new Date().toISOString() })
      .eq("id", duel.id)
      .in("status", ["waiting", "active"]);
    return { ...duel, status: "expired" };
  }
  return duel;
}

async function createKnowledgeDuel(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "duel_create", 10, 3600);
  const since = new Date(Date.now() - 24 * 3600 * 1000).toISOString();
  const recent = await context.client
    .from("knowledge_duels")
    .select("id", { count: "exact", head: true })
    .eq("creator_id", appUid)
    .gte("created_at", since);
  if (recent.error) throw new Error("not_available");
  if ((recent.count ?? 0) >= 3) throw new Error("duel_limit");
  const bank = await context.client
    .from("knowledge_duel_question_bank")
    .select("id")
    .eq("topic", "math")
    .eq("difficulty", "basic")
    .eq("is_active", true)
    .limit(50);
  if (bank.error) throw new Error("not_available");
  const questionIds = ((bank.data ?? []) as Record<string, unknown>[])
    .map((row) => boundedString(row.id, 64))
    .filter(Boolean);
  if (questionIds.length < 5) throw new Error("duel_unavailable");
  for (let i = questionIds.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [questionIds[i], questionIds[j]] = [questionIds[j], questionIds[i]];
  }
  const dealt = questionIds.slice(0, 5);
  const expiresAt = new Date(Date.now() + 15 * 60 * 1000).toISOString();
  for (let attempt = 0; attempt < 4; attempt++) {
    const inviteCode = duelInviteCode();
    const inserted = await context.client
      .from("knowledge_duels")
      .insert({
        invite_code: inviteCode,
        creator_id: appUid,
        topic: "math",
        difficulty: "basic",
        expires_at: expiresAt,
      })
      .select("id")
      .single();
    if (inserted.error) {
      // A code collision retries with a fresh code; anything else is the
      // backend saying no.
      if (String(inserted.error.code ?? "") === "23505") continue;
      throw new Error("not_available");
    }
    const duelId = boundedString((inserted.data as Record<string, unknown>).id, 64);
    const seat = await context.client
      .from("knowledge_duel_participants")
      .insert({ duel_id: duelId, user_id: appUid, seat: 1 });
    const rounds = await context.client
      .from("knowledge_duel_rounds")
      .insert(dealt.map((questionId, index) => ({
        duel_id: duelId,
        sequence: index + 1,
        question_id: questionId,
      })));
    if (seat.error || rounds.error) {
      await context.client.from("knowledge_duels").delete().eq("id", duelId);
      throw new Error("not_available");
    }
    return { duel_id: duelId, invite_code: inviteCode, expires_at: expiresAt, status: "waiting" };
  }
  throw new Error("duel_unavailable");
}

async function joinKnowledgeDuel(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "duel_join", 30, 3600);
  const code = boundedString(body.invite_code, 16).toUpperCase();
  if (!DUEL_CODE_PATTERN.test(code)) throw new Error("duel_not_found");
  const found = await context.client
    .from("knowledge_duels")
    .select("id, creator_id, status, expires_at, question_count")
    .eq("invite_code", code)
    .maybeSingle();
  if (found.error) throw new Error("not_available");
  if (!found.data) throw new Error("duel_not_found");
  const duel = await expireDuelIfDue(context, found.data as Record<string, unknown>);
  if (boundedString(duel.creator_id, MAX_UID_LENGTH) === appUid) {
    throw new Error("duel_self_join");
  }
  if (boundedString(duel.status, 16) !== "waiting") {
    throw new Error("duel_unavailable");
  }
  const seat = await context.client
    .from("knowledge_duel_participants")
    .insert({ duel_id: duel.id, user_id: appUid, seat: 2 });
  if (seat.error) {
    // Seat 2 taken (or this member already in) between read and insert.
    throw new Error("duel_unavailable");
  }
  const activated = await context.client
    .from("knowledge_duels")
    .update({ status: "active", updated_at: new Date().toISOString() })
    .eq("id", duel.id)
    .eq("status", "waiting");
  if (activated.error) throw new Error("not_available");
  return { duel_id: boundedString(duel.id, 64), status: "active" };
}

async function ownDuel(
  context: ServiceContext,
  appUid: string,
  rawId: unknown,
): Promise<Record<string, unknown>> {
  const duelId = boundedString(rawId, 64);
  if (!UUID_PATTERN.test(duelId)) throw new Error("validation");
  const participant = await context.client
    .from("knowledge_duel_participants")
    .select("duel_id")
    .eq("duel_id", duelId)
    .eq("user_id", appUid)
    .maybeSingle();
  if (participant.error) throw new Error("not_available");
  if (!participant.data) throw new Error("duel_not_participant");
  const found = await context.client
    .from("knowledge_duels")
    .select("id, invite_code, creator_id, topic, difficulty, status, question_count, expires_at")
    .eq("id", duelId)
    .maybeSingle();
  if (found.error || !found.data) throw new Error("not_available");
  return expireDuelIfDue(context, found.data as Record<string, unknown>);
}

async function loadKnowledgeDuelState(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "duel_state", 240, 60);
  const duel = await ownDuel(context, appUid, body.duel_id);
  const duelId = boundedString(duel.id, 64);
  const status = boundedString(duel.status, 16);
  const questionCount = Number(duel.question_count ?? 5);
  const [answers, participants] = await Promise.all([
    context.client
      .from("knowledge_duel_answers")
      .select("user_id, is_correct")
      .eq("duel_id", duelId)
      .limit(20),
    context.client
      .from("knowledge_duel_participants")
      .select("user_id, seat, completed_at")
      .eq("duel_id", duelId)
      .limit(4),
  ]);
  if (answers.error || participants.error) throw new Error("not_available");
  const answerRows = (answers.data ?? []) as Record<string, unknown>[];
  const mine = answerRows.filter(
    (row) => boundedString(row.user_id, MAX_UID_LENGTH) === appUid,
  );
  const answered = mine.length;
  const myScore = mine.filter((row) => row.is_correct === true).length;
  const participantRows = (participants.data ?? []) as Record<string, unknown>[];
  const opponent = participantRows.find(
    (row) => boundedString(row.user_id, MAX_UID_LENGTH) !== appUid,
  );
  let round: Record<string, unknown> | null = null;
  if (status === "active" && answered < questionCount) {
    const dealt = await context.client
      .from("knowledge_duel_rounds")
      .select("sequence, question_id")
      .eq("duel_id", duelId)
      .eq("sequence", answered + 1)
      .maybeSingle();
    const questionId = boundedString(
      (dealt.data as Record<string, unknown> | null)?.question_id,
      64,
    );
    if (questionId) {
      const question = await context.client
        .from("knowledge_duel_question_bank")
        .select("prompt_ar, prompt_en, options")
        .eq("id", questionId)
        .maybeSingle();
      const row = question.data as Record<string, unknown> | null;
      if (row) {
        round = {
          sequence: answered + 1,
          prompt_ar: boundedString(row.prompt_ar, 500),
          prompt_en: boundedString(row.prompt_en, 500),
          options: Array.isArray(row.options) ? row.options : [],
        };
      }
    }
  }
  let result: Record<string, unknown> | null = null;
  if (status === "completed") {
    const opponentScore = answerRows
      .filter((row) => boundedString(row.user_id, MAX_UID_LENGTH) !== appUid)
      .filter((row) => row.is_correct === true).length;
    result = {
      my_score: myScore,
      opponent_score: opponentScore,
      outcome: myScore > opponentScore ? "win" : myScore === opponentScore ? "tie" : "loss",
    };
  }
  return {
    duel_id: duelId,
    status,
    topic: boundedString(duel.topic, 32),
    difficulty: boundedString(duel.difficulty, 32),
    invite_code: boundedString(duel.creator_id, MAX_UID_LENGTH) === appUid
      ? boundedString(duel.invite_code, 16)
      : null,
    expires_at: duel.expires_at ?? null,
    question_count: questionCount,
    answered_count: answered,
    round,
    opponent_joined: Boolean(opponent),
    opponent_finished: Boolean(opponent?.completed_at),
    result,
  };
}

async function answerKnowledgeDuel(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "duel_answer", 120, 3600);
  const duel = await ownDuel(context, appUid, body.duel_id);
  const duelId = boundedString(duel.id, 64);
  const sequence = Number(body.sequence);
  const answer = boundedString(body.answer, 100);
  if (!Number.isInteger(sequence) || sequence < 1 || sequence > 5 || !answer) {
    throw new Error("validation");
  }
  if (boundedString(duel.status, 16) !== "active") {
    throw new Error("duel_not_active");
  }
  const mine = await context.client
    .from("knowledge_duel_answers")
    .select("sequence", { count: "exact", head: true })
    .eq("duel_id", duelId)
    .eq("user_id", appUid);
  if (mine.error) throw new Error("not_available");
  if (sequence !== (mine.count ?? 0) + 1) throw new Error("duel_sequence");
  const dealt = await context.client
    .from("knowledge_duel_rounds")
    .select("question_id")
    .eq("duel_id", duelId)
    .eq("sequence", sequence)
    .maybeSingle();
  const questionId = boundedString(
    (dealt.data as Record<string, unknown> | null)?.question_id,
    64,
  );
  if (!questionId) throw new Error("duel_unavailable");
  const question = await context.client
    .from("knowledge_duel_question_bank")
    .select("normalized_answer")
    .eq("id", questionId)
    .maybeSingle();
  const correctAnswer = boundedString(
    (question.data as Record<string, unknown> | null)?.normalized_answer,
    100,
  );
  if (!correctAnswer) throw new Error("duel_unavailable");
  const isCorrect = answer.trim().toLowerCase() === correctAnswer.trim().toLowerCase();
  const inserted = await context.client
    .from("knowledge_duel_answers")
    .insert({
      duel_id: duelId,
      user_id: appUid,
      sequence,
      answer,
      is_correct: isCorrect,
    });
  if (inserted.error) {
    // The primary key is the sequence guard's backstop: a double-tap lands
    // here instead of answering twice.
    if (String(inserted.error.code ?? "") === "23505") {
      throw new Error("duel_sequence");
    }
    throw new Error("not_available");
  }
  const questionCount = Number(duel.question_count ?? 5);
  if (sequence === questionCount) {
    await context.client
      .from("knowledge_duel_participants")
      .update({ completed_at: new Date().toISOString() })
      .eq("duel_id", duelId)
      .eq("user_id", appUid);
  }
  const participants = await context.client
    .from("knowledge_duel_participants")
    .select("completed_at")
    .eq("duel_id", duelId)
    .limit(4);
  const rows = (participants.data ?? []) as Record<string, unknown>[];
  const completed = rows.length === 2 && rows.every((row) => row.completed_at);
  if (completed) {
    await context.client
      .from("knowledge_duels")
      .update({
        status: "completed",
        completed_at: new Date().toISOString(),
        updated_at: new Date().toISOString(),
      })
      .eq("id", duelId)
      .eq("status", "active");
  }
  return { accepted: true, answered_count: sequence, completed };
}

// --- Analytics depth ---------------------------------------------------------
//
// The web dashboard's two missing reads: the member's own category
// breakdown + full attempts table, and the teacher's per-quiz student
// progress (get_teacher_quiz_progress). Both are composed here from
// completions/quizzes/classroom_students with the caller scoped in: own
// attempts only for the first, quiz owner or classroom creator only for
// the second.

async function loadAnalyticsDepth(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "analytics_depth", 120, 60);
  const requested = Number(body.limit);
  const limit = Number.isInteger(requested)
    ? Math.min(Math.max(requested, 1), 200)
    : 100;
  const completions = await context.client
    .from("completions")
    .select("id, quiz_id, quiz_title, score, total_questions, created_at")
    .eq("taker_id", appUid)
    .order("created_at", { ascending: false })
    .limit(limit);
  if (completions.error) throw new Error("not_available");
  const rows = (completions.data ?? []) as Record<string, unknown>[];
  const quizIds = [...new Set(
    rows.map((row) => boundedString(row.quiz_id, MAX_QUIZ_ID_LENGTH)).filter(Boolean),
  )];
  const categoryByQuiz = new Map<string, string>();
  if (quizIds.length > 0) {
    const quizzes = await context.client
      .from("quizzes")
      .select("id, category")
      .in("id", quizIds.slice(0, 200));
    for (const quiz of (quizzes.data ?? []) as Record<string, unknown>[]) {
      categoryByQuiz.set(
        boundedString(quiz.id, MAX_QUIZ_ID_LENGTH),
        boundedString(quiz.category, MAX_CATEGORY_LENGTH) || "عام",
      );
    }
  }
  const attempts = rows.map((row) => {
    const score = Number(row.score ?? 0);
    const total = Number(row.total_questions ?? 0);
    return {
      id: boundedString(row.id, 200),
      quiz_id: boundedString(row.quiz_id, MAX_QUIZ_ID_LENGTH),
      quiz_title: boundedString(row.quiz_title, 200) || "اختبار",
      category: categoryByQuiz.get(boundedString(row.quiz_id, MAX_QUIZ_ID_LENGTH)) ?? "عام",
      score,
      total_questions: total,
      percent: total > 0 ? Math.round((score / total) * 100) : 0,
      created_at: row.created_at ?? null,
    };
  });
  const byCategory = new Map<string, {
    attempts: number;
    correct: number;
    questions: number;
    last_attempt_at: unknown;
  }>();
  for (const attempt of attempts) {
    const bucket = byCategory.get(attempt.category)
      ?? { attempts: 0, correct: 0, questions: 0, last_attempt_at: null };
    bucket.attempts++;
    bucket.correct += attempt.score;
    bucket.questions += attempt.total_questions;
    if (!bucket.last_attempt_at) bucket.last_attempt_at = attempt.created_at;
    byCategory.set(attempt.category, bucket);
  }
  const categories = [...byCategory.entries()]
    .map(([category, bucket]) => ({
      category,
      attempts: bucket.attempts,
      correct: bucket.correct,
      questions: bucket.questions,
      accuracy: bucket.questions > 0
        ? Math.round((bucket.correct / bucket.questions) * 100)
        : 0,
      last_attempt_at: bucket.last_attempt_at,
    }))
    .sort((a, b) => b.attempts - a.attempts)
    .slice(0, 40);
  return { categories, attempts };
}

/// The caller's own quizzes for the teacher picker, classroom ones first:
/// progress only exists where a classroom roster does.
async function loadTeacherQuizzes(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown> = {},
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "teacher_quizzes", 120, 60);
  const offset = boundedOffset(body);
  const result = await context.client
    .from("quizzes")
    .select("id, title, category, classroom_id, total_plays, created_at")
    .eq("creator_id", appUid)
    .order("created_at", { ascending: false })
    .range(offset, offset + 99);
  if (result.error) throw new Error("not_available");
  const quizzes = ((result.data ?? []) as Record<string, unknown>[]).map((row) => ({
    id: boundedString(row.id, MAX_QUIZ_ID_LENGTH),
    title: boundedString(row.title, 200) || "اختبار",
    category: boundedString(row.category, MAX_CATEGORY_LENGTH),
    classroom_id: boundedString(row.classroom_id, 200) || null,
    total_plays: Number(row.total_plays ?? 0),
    created_at: row.created_at ?? null,
  })).sort((a, b) => Number(Boolean(b.classroom_id)) - Number(Boolean(a.classroom_id)));
  return { quizzes };
}

/// Per-student progress on one quiz, the web's get_teacher_quiz_progress:
/// the classroom roster against each student's latest completion. The
/// caller must own the quiz or have created its classroom; a quiz with no
/// classroom has no roster, so it answers with the takers it does have
/// (owner-scoped) instead of the web RPC's refusal — the phone's teacher
/// view covers own quizzes, not only classroom ones.
async function loadTeacherQuizProgress(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "teacher_quiz_progress", 120, 60);
  const quizId = boundedString(body.quiz_id, MAX_QUIZ_ID_LENGTH);
  if (!quizId) throw new Error("validation");
  const quizResult = await context.client
    .from("quizzes")
    .select("id, title, creator_id, classroom_id")
    .eq("id", quizId)
    .maybeSingle();
  if (quizResult.error) throw new Error("not_available");
  const quiz = quizResult.data as Record<string, unknown> | null;
  if (!quiz) throw new Error("not_found");
  const classroomId = boundedString(quiz.classroom_id, 200);
  let allowed = boundedString(quiz.creator_id, MAX_UID_LENGTH) === appUid;
  if (!allowed && classroomId) {
    const classroom = await context.client
      .from("classrooms")
      .select("id")
      .eq("id", classroomId)
      .eq("created_by", appUid)
      .maybeSingle();
    allowed = Boolean(classroom.data);
  }
  if (!allowed) throw new Error("teacher_forbidden");

  const completions = await context.client
    .from("completions")
    .select("taker_id, taker_name, score, total_questions, created_at")
    .eq("quiz_id", quizId)
    .order("created_at", { ascending: false })
    .limit(2000);
  if (completions.error) throw new Error("not_available");
  const completionRows = (completions.data ?? []) as Record<string, unknown>[];
  const latestByStudent = new Map<string, Record<string, unknown>>();
  const attemptsByStudent = new Map<string, number>();
  for (const row of completionRows) {
    const studentId = boundedString(row.taker_id, MAX_UID_LENGTH);
    if (!studentId) continue;
    attemptsByStudent.set(studentId, (attemptsByStudent.get(studentId) ?? 0) + 1);
    if (!latestByStudent.has(studentId)) latestByStudent.set(studentId, row);
  }

  type StudentRow = {
    student_id: string;
    student_name: string;
    student_photo: string | null;
    completed: boolean;
    score: number | null;
    total_questions: number | null;
    percent: number | null;
    completed_at: unknown;
    attempts_count: number;
  };
  const shape = (
    studentId: string,
    name: string,
    photo: string | null,
  ): StudentRow => {
    const latest = latestByStudent.get(studentId);
    const score = latest ? Number(latest.score ?? 0) : null;
    const total = latest ? Number(latest.total_questions ?? 0) : null;
    return {
      student_id: studentId,
      student_name: name || "طالب",
      student_photo: photo,
      completed: Boolean(latest),
      score,
      total_questions: total,
      percent: score !== null && total !== null && total > 0
        ? Math.round((score / total) * 100)
        : null,
      completed_at: latest?.created_at ?? null,
      attempts_count: attemptsByStudent.get(studentId) ?? 0,
    };
  };

  let students: StudentRow[];
  if (classroomId) {
    const roster = await context.client
      .from("classroom_students")
      .select("student_id, student_name, student_photo")
      .eq("class_id", classroomId)
      .limit(500);
    if (roster.error) throw new Error("not_available");
    students = ((roster.data ?? []) as Record<string, unknown>[]).map((row) =>
      shape(
        boundedString(row.student_id, MAX_UID_LENGTH),
        boundedString(row.student_name, MAX_NAME_LENGTH),
        boundedString(row.student_photo, MAX_PHOTO_LENGTH) || null,
      )
    );
  } else {
    students = [...latestByStudent.entries()].map(([studentId, row]) =>
      shape(studentId, boundedString(row.taker_name, MAX_NAME_LENGTH), null)
    );
  }
  students.sort((a, b) =>
    Number(b.completed) - Number(a.completed)
    || a.student_name.localeCompare(b.student_name)
  );
  const completedStudents = students.filter((student) => student.completed);
  const averagePercent = completedStudents.length > 0
    ? Math.round(
      completedStudents.reduce((sum, student) => sum + (student.percent ?? 0), 0)
        / completedStudents.length,
    )
    : null;
  return {
    quiz_id: quizId,
    quiz_title: boundedString(quiz.title, 200),
    classroom_id: classroomId || null,
    students: students.slice(0, 500),
    summary: {
      students: students.length,
      completed: completedStudents.length,
      attempts: completionRows.length,
      average_percent: averagePercent,
    },
  };
}


// --- Parity Depth-3B ----------------------------------------------------------
// Global search members, handle check, onboarding-tour progress, referral,
// motivation (streak / brain / happy hour), season leaderboard + enroll,
// explore personalization signals, and the platform gate read bootstrap
// carries. Every action is scoped by the uid resolved from the Firebase
// token; wrappers live in migration 20261214150000 and answer not_available
// until the owner applies it, which the app renders as an honest
// unavailable section, never invented numbers.

/// The platform gate the web shell reads (App.tsx platformMaintenanceActive
/// from platform_settings, admin bypass) plus the account's own suspension
/// flag (AuthContext polls users.is_suspended and blocks sign-in). Read
/// fail-soft: a missing settings row means no maintenance, exactly as the
/// web treats an unread flag; suspension defaults false only when the row
/// itself cannot be read, and loadProfile carries the same flag.
async function loadPlatformGate(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  const [settings, me] = await Promise.all([
    context.client
      .from("platform_settings")
      .select("maintenance_mode, allow_registrations")
      .limit(1),
    context.client
      .from("users")
      .select("is_admin, is_suspended")
      .eq("uid", appUid)
      .maybeSingle(),
  ]);
  const row = !settings.error && Array.isArray(settings.data)
    ? settings.data[0] as Record<string, unknown> | undefined
    : undefined;
  const mine = !me.error && me.data ? me.data as Record<string, unknown> : null;
  return {
    maintenance_mode: row?.maintenance_mode === true,
    allow_registrations: row ? row.allow_registrations !== false : true,
    is_admin: socialIsAdmin(mine, appUid),
    is_suspended: mine?.is_suspended === true,
  };
}

/// Member search for the global search sheet. Name or @handle, public
/// fields only. Privacy: a member who hid their social stats
/// (social:hidden in users.location) is not listed for anyone but
/// themselves; blocks hide both directions, as in community/DMs; suspended
/// accounts are not listed. The query is bounded and rate-limited; there
/// is no browse-all mode (empty query answers empty).
async function searchMembers(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const query = boundedString(body.query, 60).replace(/^@/, "");
  if (query.length < 2) return { members: [] };
  await parityRateLimit(context, appUid, "member_search", 60, 60);
  const needle = `%${escapeLike(query)}%`;
  const result = await context.client
    .from("users")
    .select("uid, name, photo_url, custom_id, active_frame_id, location, is_suspended, is_premium")
    .or(`name.ilike.${needle},custom_id.ilike.${needle}`)
    .limit(30);
  if (result.error) throw new Error("conflict");
  const blocks = await blockSets(context, appUid).catch(() => ({
    mine: new Set<string>(),
    theirs: new Set<string>(),
    available: false,
  }));
  const rows = ((result.data ?? []) as Record<string, unknown>[])
    .filter((row) => {
      const uid = boundedString(row.uid, MAX_UID_LENGTH);
      if (!uid) return false;
      if (uid === appUid) return true;
      if (row.is_suspended === true) return false;
      if (blocks.mine.has(uid) || blocks.theirs.has(uid)) return false;
      return parseProfileLocation(row.location).socialVisible;
    })
    .slice(0, 12)
    .map((row) => ({
      uid: row.uid,
      name: row.name ?? "",
      photo_url: row.photo_url ?? "",
      custom_id: row.custom_id ?? "",
      active_frame_id: row.active_frame_id ?? "",
      is_premium: row.is_premium === true,
      is_self: row.uid === appUid,
    }));
  return { members: rows };
}

/// Is this @handle free for me? The same alphabet/reserved/uniqueness
/// rules update_profile enforces, so the check can never promise what the
/// save would refuse.
async function checkHandle(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const handle = boundedString(body.handle, 64).replace(/^@/, "").toLowerCase();
  await parityRateLimit(context, appUid, "handle_check", 60, 60);
  if (!/^[a-z0-9_]{3,24}$/.test(handle) || RESERVED_HANDLES.has(handle)) {
    return { handle, available: false, reason: "invalid" };
  }
  const clash = await context.client
    .from("users")
    .select("uid")
    .ilike("custom_id", escapeLike(handle))
    .neq("uid", appUid)
    .limit(1);
  if (clash.error) throw new Error("conflict");
  const taken = Boolean(clash.data && clash.data.length > 0);
  return { handle, available: !taken, reason: taken ? "taken" : "free" };
}

/// Onboarding-tour progress: the web robot guide's per-person record
/// (user_app_guide), read/written for the app uid. The tour's own tab id
/// is "app-tour"; the record merges, never shrinks.
async function loadGuideProgress(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "guide_progress", 120, 60);
  const data = await rpcFor(context, "get_app_guide_progress_for", {
    p_actor_uid: appUid,
  });
  return { progress: asObject(data) };
}

async function markGuideShown(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const tab = boundedString(body.tab, 80) || "app-tour";
  const rawIds = Array.isArray(body.update_ids) ? body.update_ids : [];
  const updateIds = rawIds
    .map((id) => boundedString(id, 80))
    .filter(Boolean)
    .slice(0, 50);
  await parityRateLimit(context, appUid, "guide_mark", 60, 3600);
  const data = await rpcFor(context, "mark_app_guide_shown_for", {
    p_actor_uid: appUid,
    p_tab: tab,
    p_update_ids: updateIds,
  });
  return { progress: asObject(data) };
}

/// Referral state: my code is my @handle when I have one, else my uid —
/// both resolve through the same users row. Counts come from the
/// referrals table; the reward (50 points each side, 5 credited attaches
/// per referrer per month) is attach_referral_for's contract, stated in
/// the payload so the app prints the server's numbers, not its own.
async function loadReferralStatus(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "referral_status", 120, 60);
  const month = new Date().toISOString().slice(0, 7);
  const [me, mine, monthCount, referredBy] = await Promise.all([
    context.client.from("users").select("custom_id").eq("uid", appUid).maybeSingle(),
    context.client.from("referrals").select("id", { count: "exact", head: true })
      .eq("referrer_id", appUid),
    context.client.from("referrals").select("id", { count: "exact", head: true })
      .eq("referrer_id", appUid).like("referral_date", `${month}%`),
    context.client.from("referrals").select("referrer_id")
      .eq("referred_user_id", appUid).maybeSingle(),
  ]);
  if (mine.error || monthCount.error) throw new Error("not_available");
  const handle = !me.error && me.data
    ? boundedString((me.data as Record<string, unknown>).custom_id, 64)
    : "";
  let referredByName = "";
  const referrerId = !referredBy.error && referredBy.data
    ? boundedString((referredBy.data as Record<string, unknown>).referrer_id, MAX_UID_LENGTH)
    : "";
  if (referrerId) {
    const referrer = await context.client
      .from("users").select("name, custom_id").eq("uid", referrerId).maybeSingle();
    if (!referrer.error && referrer.data) {
      const row = referrer.data as Record<string, unknown>;
      referredByName = boundedString(row.name, MAX_NAME_LENGTH) ||
        boundedString(row.custom_id, 64);
    }
  }
  return {
    code: handle || appUid,
    handle,
    referrals_total: mine.count ?? 0,
    referrals_this_month: monthCount.count ?? 0,
    monthly_cap: 5,
    points_each: 50,
    already_referred: referrerId !== "",
    referred_by_name: referredByName,
  };
}

/// Attach whoever invited me, by code (@handle or uid). Once ever, never
/// myself; the wrapper pays both sides through the rewards ledger.
async function attachReferral(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const code = boundedString(body.code, 256).replace(/^@/, "").trim();
  if (!code) throw new Error("validation");
  await parityRateLimit(context, appUid, "referral_attach", 10, 3600);
  let referrerId = "";
  const byHandle = await context.client
    .from("users").select("uid").ilike("custom_id", escapeLike(code.toLowerCase()))
    .limit(1);
  if (!byHandle.error && byHandle.data && byHandle.data.length > 0) {
    referrerId = boundedString(
      (byHandle.data[0] as Record<string, unknown>).uid, MAX_UID_LENGTH);
  } else {
    const byUid = await context.client
      .from("users").select("uid").eq("uid", code).maybeSingle();
    if (!byUid.error && byUid.data) {
      referrerId = boundedString(
        (byUid.data as Record<string, unknown>).uid, MAX_UID_LENGTH);
    }
  }
  if (!referrerId) throw new Error("referral_not_found");
  const data = asObject(await rpcFor(context, "attach_referral_for", {
    p_actor_uid: appUid,
    p_referrer_id: referrerId,
  }));
  if (data.success !== true) {
    const reason = boundedString(data.reason, 40);
    if (reason === "self_referral") throw new Error("referral_self");
    if (reason === "already_referred") throw new Error("referral_already");
    if (reason === "monthly_cap") throw new Error("referral_cap");
    throw new Error("referral_not_found");
  }
  return {
    attached: true,
    points: Number(data.points ?? 50),
    referrer_points: Number(data.referrer_points ?? 50),
  };
}

/// Motivation status: streak, today's brain challenge, referrals and the
/// happy-hour window in one read (get_motivation_status_for).
async function loadMotivationStatus(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "motivation_status", 120, 60);
  const data = await rpcFor(context, "get_motivation_status_for", {
    p_actor_uid: appUid,
  });
  return { motivation: asObject(data) };
}

async function submitBrainChallenge(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const answer = boundedString(body.answer, 300);
  if (!answer) throw new Error("validation");
  await parityRateLimit(context, appUid, "brain_submit", 10, 3600);
  const data = await rpcFor(context, "submit_brain_challenge_for", {
    p_actor_uid: appUid,
    p_answer: answer,
  });
  return { result: asObject(data) };
}

async function checkInStreak(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "streak_checkin", 10, 3600);
  const data = await rpcFor(context, "update_daily_streak_for", {
    p_actor_uid: appUid,
  });
  return { result: asObject(data) };
}

/// The active season's leaderboard (season_members, the table
/// get_season_leaderboard reads) plus whether I am enrolled. The web's
/// learning-season panel deliberately shows no public ranking; this board
/// is the seasons table's own ranking, shown in the app's leaderboard
/// where rankings already live. Names are re-read from users so a renamed
/// member is not frozen under an old snapshot; hidden-social members keep
/// their score row but lose their handle/photo door.
async function loadSeasonLeaderboard(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "season_leaderboard", 120, 60);
  const nowIso = new Date().toISOString();
  const seasons = await context.client.from("seasons")
    .select("id, name, name_ar, description, description_ar, start_date, end_date, max_participants")
    .eq("is_active", true).eq("is_archived", false)
    .lte("start_date", nowIso).gte("end_date", nowIso)
    .order("end_date", { ascending: true }).limit(1);
  if (seasons.error) throw new Error("not_available");
  const season = Array.isArray(seasons.data) && seasons.data.length > 0
    ? seasons.data[0] as Record<string, unknown>
    : null;
  if (!season) return { season: null, entries: [], enrolled: false, my_rank: null };
  const seasonId = boundedString(season.id, 200);
  const [members, mine, memberCount] = await Promise.all([
    context.client.from("season_members")
      .select("user_id, user_name, total_score, quizzes_completed, joined_at")
      .eq("season_id", seasonId)
      .order("total_score", { ascending: false })
      .order("joined_at", { ascending: true })
      .limit(50),
    context.client.from("season_members")
      .select("total_score, quizzes_completed")
      .eq("season_id", seasonId).eq("user_id", appUid).maybeSingle(),
    context.client.from("season_members")
      .select("id", { count: "exact", head: true }).eq("season_id", seasonId),
  ]);
  if (members.error) throw new Error("not_available");
  const rows = (members.data ?? []) as Record<string, unknown>[];
  const ids = rows.map((row) => boundedString(row.user_id, MAX_UID_LENGTH)).filter(Boolean);
  const usersById = new Map<string, Record<string, unknown>>();
  if (ids.length > 0) {
    const users = await context.client
      .from("users")
      .select("uid, name, photo_url, custom_id, active_frame_id, location")
      .in("uid", ids);
    if (!users.error && Array.isArray(users.data)) {
      for (const user of users.data as Record<string, unknown>[]) {
        usersById.set(boundedString(user.uid, MAX_UID_LENGTH), user);
      }
    }
  }
  let myRank: number | null = null;
  const entries = rows.map((row, index) => {
    const uid = boundedString(row.user_id, MAX_UID_LENGTH);
    const user = usersById.get(uid);
    const visible = uid === appUid ||
      (user ? parseProfileLocation(user.location).socialVisible : true);
    if (uid === appUid) myRank = index + 1;
    return {
      rank: index + 1,
      user_id: uid,
      name: (user && boundedString(user.name, MAX_NAME_LENGTH)) ||
        boundedString(row.user_name, MAX_NAME_LENGTH) || "عضو QuizSpace",
      photo_url: visible && user ? boundedString(user.photo_url, MAX_PHOTO_LENGTH) : "",
      custom_id: visible && user ? boundedString(user.custom_id, 64) : "",
      active_frame_id: user ? boundedString(user.active_frame_id, MAX_FRAME_ID_LENGTH) : "",
      total_score: Number(row.total_score ?? 0),
      quizzes_completed: Number(row.quizzes_completed ?? 0),
      is_self: uid === appUid,
    };
  });
  return {
    season: {
      id: seasonId,
      name: season.name ?? "",
      name_ar: season.name_ar ?? null,
      description_ar: season.description_ar ?? null,
      ends_at: season.end_date ?? null,
      max_participants: season.max_participants ?? null,
      members_count: memberCount.error ? entries.length : (memberCount.count ?? entries.length),
    },
    entries,
    enrolled: !mine.error && mine.data != null,
    my_rank: myRank,
    my_score: !mine.error && mine.data
      ? Number((mine.data as Record<string, unknown>).total_score ?? 0)
      : null,
  };
}

async function enrollInSeason(
  context: ServiceContext,
  appUid: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const seasonId = boundedString(body.season_id, 200);
  if (!seasonId) throw new Error("validation");
  await parityRateLimit(context, appUid, "season_enroll", 10, 3600);
  try {
    const data = await rpcFor(context, "enroll_in_season_for", {
      p_actor_uid: appUid,
      p_season_id: seasonId,
    });
    return asObject(data);
  } catch (error) {
    const message = rpcRefusal(error);
    if (message === "not_available") throw error;
    if (/full/i.test(message)) throw new Error("season_full");
    if (/not active/i.test(message)) throw new Error("season_inactive");
    if (/not found/i.test(message)) throw new Error("not_found");
    throw new Error("conflict");
  }
}

/// Explore «لك» signals: the same three reads the web's ExploreSection
/// makes (own completions, bookmarks, followed creators), scoped to the
/// actor. Ids only — the ranking itself is the web's forYouFeed scoring,
/// run on the phone over the public catalog it already holds.
async function loadExploreSignals(
  context: ServiceContext,
  appUid: string,
): Promise<Record<string, unknown>> {
  await parityRateLimit(context, appUid, "explore_signals", 120, 60);
  const [completions, bookmarks, follows] = await Promise.all([
    context.client.from("completions").select("quiz_id")
      .eq("taker_id", appUid).order("created_at", { ascending: false }).limit(300),
    context.client.from("bookmarks").select("quiz_id")
      .eq("user_id", appUid).limit(300),
    context.client.from("follows").select("following_id")
      .eq("follower_id", appUid).limit(300),
  ]);
  const ids = (result: { data: unknown; error: unknown }, column: string): string[] =>
    result.error || !Array.isArray(result.data)
      ? []
      : (result.data as Record<string, unknown>[])
        .map((row) => boundedString(row[column], MAX_UID_LENGTH))
        .filter(Boolean);
  return {
    completed_quiz_ids: ids(completions, "quiz_id"),
    bookmarked_quiz_ids: ids(bookmarks, "quiz_id"),
    followed_creator_ids: ids(follows, "following_id"),
  };
}


/// Unified 2FA gate (account-security function owns enrollment): when the
/// member enabled two-factor, every app action needs this device's trusted
/// session token. Fails open only while the qs_* migration is not applied
/// yet, so deploying this function before the SQL cannot lock the app out.
async function twoFactorGate(context: ServiceContext, appUid: string, body: Record<string, unknown>): Promise<boolean> {
  const deviceId = boundedString(body.device_id, 128);
  const token = boundedString(body.device_session_token, 256);
  const { data: session, error: sessionError } = deviceId
    ? await context.client
      .from("qs_device_sessions").select("session_token_hash, trusted, revoked_at")
      .eq("user_id", appUid).eq("device_id", deviceId).maybeSingle()
    : { data: null, error: null };
  if (sessionError) return true; // migration not applied yet
  // A revoked installation is refused even with 2FA off; the app signs out
  // and rotates its device id, so a fresh deliberate sign-in still works.
  if (session?.revoked_at) return false;
  const { data: security, error } = await context.client
    .from("qs_account_security").select("totp_enabled").eq("user_id", appUid).maybeSingle();
  if (error || !security || security.totp_enabled !== true) return true;
  if (!deviceId || !token) return false;
  if (!session || session.trusted !== true ||
      typeof session.session_token_hash !== "string") return false;
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(token));
  const hash = Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("");
  if (hash !== session.session_token_hash) return false;
  await context.client.from("qs_device_sessions")
    .update({ last_seen_at: new Date().toISOString() })
    .eq("user_id", appUid).eq("device_id", deviceId);
  return true;
}

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return response({}, 204);
  if (request.method !== "POST") return genericFailure(405);

  try {
    const token = readBearer(request);
    if (!token) return genericFailure();

    const context = createServiceContext();
    const claims = await verifyFirebaseToken(token, context.firebaseProjectId);
    const identity = await resolveQuizSpaceUid(context, claims);

    let body: Record<string, unknown>;
    try {
      const parsed = await request.json();
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return genericFailure(400);
      body = parsed as Record<string, unknown>;
    } catch (_) {
      return genericFailure(400);
    }

    const action = boundedString(body.action, 32) || "bootstrap";
    if (!await twoFactorGate(context, identity.uid, body)) {
      return response({
        error: "أكمل التحقق بخطوتين على الجهاز ده الأول، أو سجّل الدخول من جديد لو الجلسة اتلغت.",
        code: "two_factor_required",
      }, 403);
    }
    if (action === "bootstrap") {
      const [profile, platform] = await Promise.all([
        loadProfile(context, identity.uid),
        loadPlatformGate(context, identity.uid),
      ]);
      return response({
        app_user_uid: identity.uid,
        created: identity.created,
        profile,
        platform,
      });
    }

    if (action === "platform_gate") {
      return response({ platform: await loadPlatformGate(context, identity.uid) });
    }

    if (action === "member_search") {
      return response(await searchMembers(context, identity.uid, body));
    }

    if (action === "handle_check") {
      return response(await checkHandle(context, identity.uid, body));
    }

    if (action === "guide_progress") {
      return response(await loadGuideProgress(context, identity.uid));
    }

    if (action === "guide_mark") {
      return response(await markGuideShown(context, identity.uid, body));
    }

    if (action === "referral_status") {
      return response(await loadReferralStatus(context, identity.uid));
    }

    if (action === "referral_attach") {
      return response(await attachReferral(context, identity.uid, body), 201);
    }

    if (action === "motivation_status") {
      return response(await loadMotivationStatus(context, identity.uid));
    }

    if (action === "brain_submit") {
      return response(await submitBrainChallenge(context, identity.uid, body), 201);
    }

    if (action === "streak_checkin") {
      return response(await checkInStreak(context, identity.uid), 201);
    }

    if (action === "season_leaderboard") {
      return response(await loadSeasonLeaderboard(context, identity.uid));
    }

    if (action === "season_enroll") {
      return response(await enrollInSeason(context, identity.uid, body), 201);
    }

    if (action === "explore_signals") {
      return response(await loadExploreSignals(context, identity.uid));
    }

    if (action === "quiz_takers") {
      const quizId = boundedString(body.quiz_id, MAX_QUIZ_ID_LENGTH);
      if (!quizId) return genericFailure(400);
      return response({ takers: await loadQuizTakers(context, identity.uid, quizId) });
    }

    if (action === "public_quizzes") {
      return response({ quizzes: await loadPublicQuizzes(context, body) });
    }

    if (action === "quiz_detail") {
      const quizId = boundedString(body.quiz_id, MAX_QUIZ_ID_LENGTH);
      if (!quizId) return genericFailure(400);
      // A daily quiz lives in the member's slot, not in quizzes; the solve
      // screen opens it by id exactly like a public quiz.
      if (quizId.startsWith("daily-")) {
        return response({ quiz: await loadDailyQuizDetails(context, identity.uid, quizId) });
      }
      return response({ quiz: await loadQuizDetails(context, identity.uid, quizId) });
    }

    if (action === "quiz_offline_pack") {
      const quizId = boundedString(body.quiz_id, MAX_QUIZ_ID_LENGTH);
      if (!quizId) return genericFailure(400);
      // Daily quizzes keep their key in the private slot tables and are
      // not packed; they stay online-checked like today.
      if (quizId.startsWith("daily-")) return genericFailure(404);
      // The pack RPC merges the private answer keys, which is where
      // they live once the cutover strips the questions column. Until
      // that migration is applied, fall back to the column itself so
      // older quizzes still pack.
      const pack = await context.client.rpc("get_quiz_offline_pack", {
        p_quiz_id: quizId,
        p_actor_uid: identity.uid,
      });
      if (!pack.error && pack.data) {
        return response({ quiz: pack.data });
      }
      return response({ quiz: await loadQuizDetails(context, identity.uid, quizId, true) });
    }

    if (action === "quiz_review") {
      const quizId = boundedString(body.quiz_id, MAX_QUIZ_ID_LENGTH);
      if (!quizId) return genericFailure(400);
      const attemptId = boundedString(body.attempt_id, MAX_QUIZ_ID_LENGTH);
      if (quizId.startsWith("daily-")) {
        try {
          return response({ review: await loadDailyQuizReview(context, identity.uid, quizId) });
        } catch (error) {
          if (error instanceof Error && error.message === "attempt_required") {
            return response({ error: "attempt_required" }, 403);
          }
          throw error;
        }
      }
      // The site's own review function: it reveals the key only once an attempt
      // is stored, so the phone reads the same verdict the web reads.
      const review = await context.client.rpc("get_quiz_review", {
        p_quiz_id: quizId,
        p_attempt_id: attemptId || null,
      });
      if (!review.error) return response({ review: review.data });
      // auth.uid() is null on this service-role path, so the web function
      // can refuse a member who did store an attempt. The actor wrapper
      // runs the same release check for the verified uid.
      const actorReview = await context.client.rpc("get_quiz_review_for", {
        p_actor_uid: identity.uid,
        p_quiz_id: quizId,
        p_attempt_id: attemptId || null,
      });
      if (!actorReview.error) return response({ review: actorReview.data });
      const message = actorReview.error.message || review.error.message || "";
      if (message.includes("attempt_required")) return response({ error: "attempt_required" }, 403);
      throw review.error;
    }

    if (action === "create_quiz") {
      return response({ quiz: await createQuiz(context, identity.uid, claims, body) }, 201);
    }

    if (action === "submit_attempt") {
      const submitQuizId = boundedString(body.quiz_id, MAX_QUIZ_ID_LENGTH);
      if (submitQuizId.startsWith("daily-")) {
        return response({
          completion: await submitDailyAttemptFromSolve(context, identity.uid, claims, body),
        }, 201);
      }
      return response({ completion: await submitQuizAttempt(context, identity.uid, claims, body) }, 201);
    }

    if (action === "update_profile") {
      return response({ user: await updateProfile(context, identity.uid, body) });
    }

    if (action === "profile_image_upload_url") {
      return response({ upload: await profileImageUploadUrl(context, identity.uid, body) }, 201);
    }

    if (action === "quiz_cover_upload_url") {
      return response({ upload: await quizCoverUploadUrl(context, identity.uid, body) }, 201);
    }

    if (action === "question_rate") {
      return response(await rateQuestion(context, identity.uid, body), 201);
    }

    if (action === "question_ratings_mine") {
      return response(await myQuestionRatings(context, identity.uid, body));
    }

    if (action === "error_bank_list") {
      return response(await loadErrorBank(context, identity.uid, body));
    }

    if (action === "error_bank_resolve") {
      return response(await resolveErrorBankItem(context, identity.uid, body));
    }

    if (action === "error_bank_clear_resolved") {
      return response(await clearResolvedErrorBank(context, identity.uid));
    }

    if (action === "smart_review") {
      return response(await loadSmartReview(context, identity.uid));
    }

    if (action === "verification_badges") {
      return response(await loadVerificationBadges(context, identity.uid));
    }

    if (action === "verification_badge_set") {
      return response(await setVerificationBadge(context, identity.uid, body));
    }

    if (action === "reward_balance") {
      return response({ balance: await loadRewardBalance(context, identity.uid) });
    }

    if (action === "exchange_stars_for_coins") {
      return response({ exchange: await exchangeStarsForCoins(context, identity.uid, body) });
    }

    if (action === "award_game_stars") {
      return response({ award: await awardGameStars(context, identity.uid, body) });
    }

    if (action === "claim_daily_gift") {
      return response({ gift: await claimDailyGift(context, identity.uid) });
    }

    if (action === "claim_lucky_wheel") {
      return response({ wheel: await claimLuckyWheel(context, identity.uid) });
    }

    if (action === "mini_game_allowance") {
      return response({ allowance: await loadMiniGameAllowances(context, identity.uid) });
    }

    if (action === "start_mini_game_session") {
      return response({ session: await startMiniGameSession(context, identity.uid, body) }, 201);
    }

    if (action === "claim_mini_game_play") {
      return response({ play: await claimMiniGamePlay(context, identity.uid, body) }, 201);
    }

    if (action === "game_progress") {
      return response({ progress: await loadGameProgress(context, identity.uid, body) });
    }

    if (action === "secret_word_progress") {
      // The ladder is the site's: the same rows, read through the same body.
      const result = await context.client.rpc("secret_word_progress_for", { p_actor_uid: identity.uid });
      if (result.error) return response({ error: "progress_unavailable", reason: result.error.message ?? "unknown" }, 503);
      return response({ progress: result.data ?? null });
    }

    if (action === "secret_word_clear_stage") {
      const stage = Number(body.stage);
      const score = Number(body.score);
      const hints = Number(body.hints_used ?? 0);
      const wrong = Number(body.wrong_attempts ?? 0);
      if (!Number.isInteger(stage) || stage < 1 || stage > 30 || !Number.isFinite(score)) return genericFailure(400);
      // The stars are the database's to work out from these two counts, exactly
      // as on the site, so a guessed password is never worth more than a clean
      // solve.
      const rawClearKey = typeof body.client_event_key === "string" ? body.client_event_key.trim() : "";
      const clearClientEventKey = /^[A-Za-z0-9_-]{1,120}$/.test(rawClearKey) ? rawClearKey : null;
      const clearArgs = {
        p_actor_uid: identity.uid,
        p_stage: stage,
        p_score: Math.max(0, Math.min(1_000_000, Math.round(score))),
        p_hints: Math.max(0, Math.min(50, Math.round(hints))),
        p_wrong: Math.max(0, Math.min(50, Math.round(wrong))),
      };
      let result = await context.client.rpc("secret_word_clear_stage_for", {
        ...clearArgs,
        p_client_event_key: clearClientEventKey,
      });
      if (result.error && /p_client_event_key|client_event_key/.test(`${result.error.message || ""}`)) {
        // Idempotency migration not applied yet: the old clear still pays.
        result = await context.client.rpc("secret_word_clear_stage_for", clearArgs);
      }
      if (result.error) return response({ error: "clear_failed", reason: result.error.message ?? "unknown" }, 409);
      const cleared = (result.data ?? {}) as Record<string, unknown>;
      return response({ clear: cleared, progress: cleared.progress ?? null }, 201);
    }

    if (action === "secret_word_ack_ad") {
      const stage = Number(body.stage);
      if (!Number.isInteger(stage) || stage < 0 || stage > 30) return genericFailure(400);
      const result = await context.client.rpc("secret_word_ack_ad_for", { p_actor_uid: identity.uid, p_stage: stage });
      if (result.error) return response({ error: "ack_failed", reason: result.error.message ?? "unknown" }, 409);
      return response({ progress: result.data ?? null });
    }

    if (action === "store_items") {
      // The shelf is the site's table, read through one body: active rows in the
      // site's order, each with whether this member already owns it.
      const result = await context.client.rpc("store_items_for", { p_actor_uid: identity.uid });
      if (result.error) return response({ error: "store_unavailable", reason: result.error.message ?? "unknown" }, 503);
      return response({ items: result.data ?? [] });
    }

    if (action === "store_purchase_item") {
      const itemId = String(body.item_id ?? "").trim();
      if (!itemId || itemId.length > 120) return genericFailure(400);
      const result = await context.client.rpc("purchase_reward_item_for", { p_actor_uid: identity.uid, p_item_id: itemId });
      if (result.error) return response({ error: "purchase_failed", reason: result.error.message ?? "unknown" }, 409);
      return response({ purchase: result.data ?? null }, 201);
    }

    if (action === "delete_quiz") {
      const quizId = String(body.quiz_id ?? "").trim();
      if (!quizId || quizId.length > 120) return genericFailure(400);
      const result = await context.client.rpc("delete_owned_quiz_for", { p_actor_uid: identity.uid, p_quiz_id: quizId });
      if (result.error) return response({ error: "delete_failed", reason: result.error.message ?? "unknown" }, 409);
      return response({ deleted: result.data === true });
    }

    if (action === "quiz_edit_draft") {
      const quizId = boundedString(body.quiz_id, MAX_QUIZ_ID_LENGTH);
      if (!quizId) return genericFailure(400);
      const draft = await context.client.rpc("quiz_edit_draft_as", {
        p_actor_uid: identity.uid,
        p_quiz_id: quizId,
      });
      if (draft.error) {
        const message = draft.error.message || "";
        if (message.includes("not_owner")) return response({ error: "not_owner" }, 403);
        if (message.includes("quiz_not_found")) return response({ error: "quiz_not_found" }, 404);
        throw draft.error;
      }
      return response({ quiz: draft.data });
    }

    if (action === "update_quiz") {
      const quizId = boundedString(body.quiz_id, MAX_QUIZ_ID_LENGTH);
      if (!quizId) return genericFailure(400);
      const rawPatch = body.patch;
      if (!rawPatch || typeof rawPatch !== "object" || Array.isArray(rawPatch)) {
        return response({ error: "missing_patch" }, 400);
      }
      // The patch is rebuilt from validated fields only: questions go
      // through the same normalization as create (essay model answers ride
      // in correctAnswer for the private-key trigger), the timer and the
      // essay mode are bounded, and a cover must sit under the caller's
      // own prefix. Anything else in the body is dropped, not forwarded.
      const source = rawPatch as Record<string, unknown>;
      const patch: Record<string, unknown> = {};
      if ("title" in source) patch.title = boundedString(source.title, 160);
      if ("description" in source) patch.description = boundedString(source.description, MAX_DESCRIPTION_LENGTH);
      if ("category" in source) patch.category = boundedString(source.category, MAX_CATEGORY_LENGTH) || "عام";
      if ("time_limit" in source || "timeLimit" in source) {
        patch.time_limit = quizCreatorFields(context, identity.uid, source).timeLimit;
      }
      if ("essay_grading_mode" in source || "essayGradingMode" in source) {
        patch.essay_grading_mode = quizCreatorFields(context, identity.uid, source).essayGradingMode;
      }
      if ("cover_url" in source || "coverUrl" in source) {
        patch.cover_url = validatedQuizCoverUrl(context, identity.uid, source.cover_url ?? source.coverUrl);
      }
      if ("questions" in source) patch.questions = normalizeQuestions(source.questions);
      if (Object.keys(patch).length === 0) return response({ error: "missing_patch" }, 400);
      await parityRateLimit(context, identity.uid, "update_quiz", 60, 3600);
      let applied = await context.client.rpc("update_owned_quiz_as", {
        p_actor_uid: identity.uid,
        p_quiz_id: quizId,
        p_patch: patch,
      });
      if (applied.error && (applied.error.message || "").includes("field_not_editable")
        && ("cover_url" in patch || "essay_grading_mode" in patch)) {
        // Pre-migration RPC: save the core patch, then land the two new
        // fields directly on the owner's row, fail-soft.
        const { cover_url: coverUrl, essay_grading_mode: essayMode, ...core } = patch;
        applied = await context.client.rpc("update_owned_quiz_as", {
          p_actor_uid: identity.uid,
          p_quiz_id: quizId,
          p_patch: core,
        });
        if (!applied.error) {
          const extra: Record<string, unknown> = {};
          if (essayMode !== undefined) extra.essay_grading_mode = essayMode;
          if (coverUrl !== undefined) extra.cover_url = coverUrl || null;
          if (Object.keys(extra).length > 0) {
            await context.client.from("quizzes").update(extra)
              .eq("id", quizId).eq("creator_id", identity.uid);
          }
        }
      }
      if (applied.error) {
        const message = applied.error.message || "";
        if (message.includes("not_owner")) return response({ error: "not_owner" }, 403);
        if (message.includes("quiz_not_found")) return response({ error: "quiz_not_found" }, 404);
        if (message.includes("field_not_editable") || message.includes("questions_must_be_array")
          || message.includes("title_required") || message.includes("title_too_long")
          || message.includes("essay_grading_mode_invalid")) {
          return response({ error: "invalid_patch" }, 400);
        }
        throw applied.error;
      }
      return response({ ok: true, quiz: (applied.data as Record<string, unknown> | null)?.quiz ?? null });
    }

    if (action === "cosmo_history") {
      // A named conversation (the list's door) reads that one; unnamed
      // keeps the original newest-conversation behaviour below.
      const named = await loadCosmoConversationHistory(context, identity.uid, body);
      if (named) return response(named);
      // Cosmo's conversations are the site's, kept per member in
      // cosmo_conversations + cosmo_messages. The app cannot read them under RLS
      // (its Supabase calls carry a Firebase token, not a Supabase session), so
      // the same rows are read here through the resolved uid.
      const result = await context.client.rpc("cosmo_history_for", {
        p_actor_uid: identity.uid,
        p_limit: 200,
      });
      if (result.error) {
        return response({ error: "cosmo_history_unavailable", reason: result.error.message ?? "unknown" }, 503);
      }
      const history = (result.data ?? {}) as Record<string, unknown>;
      return response({
        conversation_id: typeof history.conversation_id === "string" ? history.conversation_id : null,
        messages: Array.isArray(history.messages) ? history.messages : [],
      });
    }

    if (action === "cosmo_append_turn") {
      // One exchange, written where the site writes it: the member's question and
      // Cosmo's answer, in the order they were said.
      const conversationId = boundedString(body.conversation_id, 120);
      const raw = Array.isArray(body.messages) ? body.messages : [];
      if (raw.length === 0 || raw.length > 10) return genericFailure(400);
      const messages: Array<{ role: string; text: string; had_image: boolean; metadata?: Record<string, unknown> }> = [];
      for (const item of raw) {
        const entry = (item ?? {}) as Record<string, unknown>;
        const role = String(entry.role ?? "");
        const text = typeof entry.text === "string" ? entry.text : "";
        if (role !== "user" && role !== "cosmo") return genericFailure(400);
        if (text.length === 0 || text.length > 100000) return genericFailure(400);
        // A message's metadata (a Cosmo file card, and whatever else the web stores beside a
        // message) travels with it, so the card is still there when the conversation is read
        // back. It is kept only as a plain object under the same 48 KB cap the database
        // enforces, and a bad one is dropped rather than failing the save.
        const metadata = keepMessageMetadata(entry.metadata);
        messages.push({ role, text, had_image: entry.had_image === true, ...(metadata ? { metadata } : {}) });
      }
      const result = await context.client.rpc("cosmo_append_for", {
        p_actor_uid: identity.uid,
        p_conversation_id: conversationId,
        p_messages: messages,
      });
      if (result.error) {
        return response({ error: "cosmo_save_failed", reason: result.error.message ?? "unknown" }, 409);
      }
      const saved = (result.data ?? {}) as Record<string, unknown>;
      return response({
        conversation_id: typeof saved.conversation_id === "string" ? saved.conversation_id : null,
        appended: Number(saved.appended ?? 0),
      }, 201);
    }

    if (action === "notification_preferences") {
      if (body.write === true) return response({ preferences: await updateNotificationPreferences(context, identity.uid, body) });
      return response({ preferences: await loadNotificationPreferences(context, identity.uid) });
    }

    if (action === "register_device_token") {
      return response(await registerDeviceToken(context, identity.uid, body), 201);
    }

    if (action === "unregister_device_token") {
      return response(await unregisterDeviceToken(context, identity.uid, body));
    }

    if (action === "bookmarks_list") {
      return response(await loadBookmarks(context, identity.uid));
    }

    if (action === "bookmark_add") {
      return response(await addBookmark(context, identity.uid, body), 201);
    }

    if (action === "bookmark_remove") {
      return response(await removeBookmark(context, identity.uid, body));
    }

    if (action === "notifications_list") {
      return response(await loadNotifications(context, identity.uid, body));
    }

    if (action === "notifications_unread") {
      return response(await loadUnreadNotificationCount(context, identity.uid));
    }

    if (action === "notification_mark_read") {
      return response(await markNotificationRead(context, identity.uid, body));
    }

    if (action === "notifications_mark_all") {
      return response(await markAllNotificationsRead(context, identity.uid));
    }

    if (action === "notification_dismiss") {
      return response(await dismissNotification(context, identity.uid, body));
    }

    if (action === "check_answer") {
      const quizId = boundedString(body.quiz_id, MAX_QUIZ_ID_LENGTH);
      const questionIndex = Number(body.question_index);
      const selectedIndex = Number(body.selected_index);
      if (!quizId || !Number.isInteger(questionIndex) || !Number.isInteger(selectedIndex)) return genericFailure(400);
      // The daily key stays private until the attempt is stored; there is
      // no honest verdict to give here, so the check is refused and the
      // solve screen leaves the pick unmarked, as on the site.
      if (quizId.startsWith("daily-")) {
        return response({ error: "daily_check_unavailable" }, 409);
      }
      // The answer key never reaches the app as a set: the server decides and
      // answers with the verdict plus the reveal for the question just
      // answered — the right option's position, its text and the explanation —
      // the same object the site's player gets (Dec 22). That is what lets a
      // wrong answer show the right one on the spot instead of waiting on a
      // second load. A daily quiz and an essay question are refused by the
      // function itself.
      const check = await context.client.rpc("check_quiz_answer", {
        p_quiz_id: quizId,
        p_question_index: questionIndex,
        p_selected_index: selectedIndex,
        p_actor_uid: identity.uid,
      });
      if (check.error) {
        return response({ error: "check_failed", reason: check.error.message ?? "unknown" }, 409);
      }
      // One question's answer, for a caller who has just answered it. The key
      // set still never leaves the server, and the per-actor check budget still
      // bounds how far anyone can walk the sheet.
      const verdict = (check.data ?? {}) as {
        correct?: unknown;
        correct_index?: unknown;
        correct_answer?: unknown;
        explanation?: unknown;
      };
      const correctIndex =
        typeof verdict.correct_index === "number" && Number.isInteger(verdict.correct_index)
          ? verdict.correct_index
          : null;
      return response({
        check: {
          correct: verdict.correct === true,
          correct_index: correctIndex,
          correct_answer: typeof verdict.correct_answer === "string" ? verdict.correct_answer : "",
          explanation: typeof verdict.explanation === "string" ? verdict.explanation : "",
        },
      });
    }

    if (action === "prime_answers") {
      const primeQuizId = boundedString(body.quiz_id, MAX_QUIZ_ID_LENGTH);
      if (!primeQuizId) return genericFailure(400);
      // The daily key stays private until the attempt is stored, so there is
      // nothing to warm for it.
      if (primeQuizId.startsWith("daily-")) return response({ primed: false, question_count: 0 });
      // The site's own warm-up: the whole answer set for the paper is read once
      // and cached server-side. The reply is a question count, never an answer.
      const primed = await context.client.rpc("prime_quiz_answers", { p_quiz_id: primeQuizId });
      if (primed.error) return response({ primed: false, question_count: 0 });
      const primedCount = Number((primed.data as { question_count?: unknown } | null)?.question_count);
      return response({
        primed: true,
        question_count: Number.isInteger(primedCount) && primedCount > 0 ? primedCount : 0,
      });
    }

    if (action === "extraction_upload_url") {
      // The app has no Supabase session, so it cannot write to the extraction
      // bucket itself. This hands it a signed URL for its own folder only, with
      // the same bucket, the same 12 MB cap and the same document types the web
      // create flow uses. The bytes then go straight to storage, which matters
      // on a mobile connection, and the worker creates the job as this user.
      const mimeType = boundedString(body.mime_type, 120).toLowerCase();
      const rawName = boundedString(body.file_name, 200);
      const byteSize = Number(body.byte_size);
      if (!EXTRACTION_MIME_TYPES.has(mimeType)) {
        return response({ error: "unsupported_file_type", mime_type: mimeType }, 415);
      }
      if (!Number.isInteger(byteSize) || byteSize <= 0 || byteSize > MAX_EXTRACTION_BYTES) {
        return response({ error: "file_too_large", max_bytes: MAX_EXTRACTION_BYTES }, 413);
      }
      const safeName = rawName.replace(/[^a-zA-Z0-9._-]+/g, "-").replace(/^-+|-+$/g, "").slice(0, 120) || "source-document";
      const storagePath = `${identity.uid}/${crypto.randomUUID()}/${safeName}`;
      const signed = await context.client.storage.from(EXTRACTION_UPLOAD_BUCKET).createSignedUploadUrl(storagePath);
      if (signed.error || !signed.data) throw new Error("upload_url_failed");
      return response({
        upload: {
          path: storagePath,
          token: signed.data.token,
          signed_url: signed.data.signedUrl,
          bucket: EXTRACTION_UPLOAD_BUCKET,
          max_bytes: MAX_EXTRACTION_BYTES,
        },
      }, 201);
    }

    if (action === "admin_quiz_audit") {
      // Keys live in a private table, so the app cannot check them itself. The
      // actor is the uid verified from the Firebase token above, never a value
      // from the request body, and the database function gates on it again.
      const quizId = boundedString(body.quiz_id, 200);
      if (quizId === "") return response({ error: "missing_quiz_id" }, 400);
      const audit = await context.client.rpc("admin_quiz_audit_as", { p_actor: identity.uid, p_quiz_id: quizId });
      if (audit.error) {
        if ((audit.error.message || "").includes("not_admin")) return response({ error: "not_admin" }, 403);
        if ((audit.error.message || "").includes("quiz_not_found")) return response({ error: "quiz_not_found" }, 404);
        throw audit.error;
      }
      return response({ audit: audit.data });
    }

    if (action === "admin_quiz_key_problems") {
      const requested = Number(body.limit);
      const limit = Number.isInteger(requested) && requested > 0 ? Math.min(requested, 200) : 50;
      const problems = await context.client.rpc("admin_quiz_key_problems_as", { p_actor: identity.uid, p_limit: limit });
      if (problems.error) {
        if ((problems.error.message || "").includes("not_admin")) return response({ error: "not_admin" }, 403);
        throw problems.error;
      }
      return response({ problems: problems.data ?? [] });
    }

    if (action === "admin_quiz_edit") {
      const quizId = boundedString(body.quiz_id, 200);
      if (quizId === "") return response({ error: "missing_quiz_id" }, 400);
      const patch = body.patch;
      if (!patch || typeof patch !== "object" || Array.isArray(patch)) {
        return response({ error: "missing_patch" }, 400);
      }
      const applied = await context.client.rpc("admin_quiz_apply_as", {
        p_actor: identity.uid,
        p_quiz_id: quizId,
        p_patch: patch,
      });
      if (applied.error) {
        const message = applied.error.message || "";
        if (message.includes("not_admin")) return response({ error: "not_admin" }, 403);
        if (message.includes("quiz_not_found")) return response({ error: "quiz_not_found" }, 404);
        if (message.includes("field_not_editable")) return response({ error: "field_not_editable" }, 400);
        if (message.includes("questions_must_be_array") || message.includes("title_required")) {
          return response({ error: "invalid_patch" }, 400);
        }
        throw applied.error;
      }
      return response({ ok: true, quiz: (applied.data as Record<string, unknown> | null)?.quiz ?? null });
    }

    if (action === "admin_delete_quiz") {
      // A delete cannot be undone, so it goes through the same audited function the
      // website calls. The actor is the uid verified from the Firebase token, and
      // the database refuses anyone whose users row is not an admin.
      const quizId = boundedString(body.quiz_id, 200);
      if (quizId === "") return response({ error: "missing_quiz_id" }, 400);
      const removed = await context.client.rpc("admin_delete_quiz_for", {
        p_actor_uid: identity.uid,
        p_quiz_id: quizId,
      });
      if (removed.error) {
        if ((removed.error.message || "").includes("not_admin")) return response({ error: "not_admin" }, 403);
        throw removed.error;
      }
      return response({ deleted: removed.data === true });
    }

    if (action === "offers_list") {
      return response(await loadOffers(context, identity.uid));
    }

    if (action === "offer_detail") {
      return response(await loadOfferDetail(context, identity.uid, body));
    }

    if (action === "public_profile") {
      return response(await loadPublicProfile(context, identity.uid, body));
    }

    if (action === "follow_toggle") {
      return response(await toggleFollow(context, identity.uid, body));
    }

    if (action === "followers_list") {
      return response(await loadFollowList(context, identity.uid, body, "followers"));
    }

    if (action === "following_list") {
      return response(await loadFollowList(context, identity.uid, body, "following"));
    }

    if (action === "rewards_summary") {
      return response(await loadRewardsSummary(context, identity.uid));
    }

    if (action === "reward_ledger") {
      return response(await loadRewardLedger(context, identity.uid, body));
    }

    if (action === "daily_challenges_claim") {
      return response(await claimDailyChallenge(context, identity.uid, body));
    }

    if (action === "weekly_tasks") {
      return response(await loadWeeklyTasks(context, identity.uid));
    }

    if (action === "weekly_task_claim") {
      return response(await claimWeeklyTask(context, identity.uid, body));
    }

    if (action === "study_timetable_get" || action === "study_timetable_save" || action === "study_timetable_set_done") {
      return response(await studyTimetable(context, identity.uid, action, body));
    }

    if ((STUDY_HUB_ACTIONS as readonly string[]).includes(action)) {
      return response(await studyHub(context, identity.uid, action as StudyHubAction, body));
    }

    if (action === "vip_weekly_leaderboard") {
      return response(await loadVipWeeklyLeaderboard(context, identity.uid));
    }

    if (action === "daily_box_status" || action === "daily_box_odds" || action === "daily_box_claim") {
      return response(await dailyBox(context, identity.uid, action, body));
    }

    if (action === "daily_quiz_slot") {
      return response(await loadDailyQuizSlot(context, identity.uid));
    }

    if (action === "daily_quiz_refresh") {
      return response(await refreshDailyQuiz(context, identity.uid, body));
    }

    if (action === "daily_quiz_submit") {
      return response(await submitDailyQuiz(context, identity.uid, claims, body), 201);
    }

    if (action === "billing_catalog") {
      return response(await loadBillingCatalog(context, identity.uid));
    }

    if (action === "membership_status") {
      await parityRateLimit(context, identity.uid, "membership_status", 120, 60);
      return response({ membership: await loadMembership(context, identity.uid) });
    }

    if (action === "coupon_validate") {
      return response(await validateCoupon(context, identity.uid, body));
    }

    if (action === "billing_submit_request") {
      return response(await submitBillingRequest(context, identity.uid, claims, body), 201);
    }

    if (action === "billing_request_trial") {
      return response(await requestTrial(context, identity.uid, claims, body), 201);
    }

    if (action === "billing_my_requests") {
      return response(await loadMyBillingRequests(context, identity.uid, body));
    }

    if (action === "store_cash_order") {
      return response(await createStoreCashOrder(context, identity.uid, body), 201);
    }

    if (action === "store_my_orders") {
      return response(await loadMyStoreOrders(context, identity.uid, body));
    }

    if (action === "classrooms_list") {
      return response(await loadClassrooms(context, identity.uid));
    }

    if (action === "classroom_create") {
      return response(await createClassroom(context, identity.uid, body), 201);
    }

    if (action === "classroom_join") {
      return response(await joinClassroom(context, identity.uid, body));
    }

    if (action === "classroom_leave") {
      return response(await leaveClassroom(context, identity.uid, body));
    }

    if (action === "classroom_delete") {
      return response(await deleteClassroom(context, identity.uid, body));
    }

    if (action === "classroom_workspace") {
      return response(await loadClassroomWorkspace(context, identity.uid, body));
    }

    if (action === "classroom_messages_list") {
      return response(await loadClassroomMessages(context, identity.uid, body));
    }

    if (action === "classroom_message_send") {
      return response(await sendClassroomMessage(context, identity.uid, body), 201);
    }

    if (action === "classroom_presence") {
      return response(await touchClassroomPresence(context, identity.uid, body));
    }

    if (action === "classroom_announcement_create") {
      return response(await createClassroomAnnouncement(context, identity.uid, body), 201);
    }

    if (action === "classroom_announcement_react") {
      return response(await reactToClassroomAnnouncement(context, identity.uid, body));
    }

    if (action === "classroom_member_remove") {
      return response(await removeClassroomMember(context, identity.uid, body));
    }

    if (action === "classroom_settings") {
      return response(await updateClassroomSettings(context, identity.uid, body));
    }

    if (action === "classroom_quizzes") {
      return response(await loadClassroomQuizzes(context, identity.uid, body));
    }

    if (action === "classroom_quiz_assign") {
      return response(await assignClassroomQuiz(context, identity.uid, body));
    }

    if (action === "classroom_assignments") {
      return response(await loadClassroomAssignments(context, identity.uid, body));
    }

    if (action === "classroom_assignment_create") {
      return response(await createClassroomAssignment(context, identity.uid, body), 201);
    }

    if (action === "classroom_submission_upsert") {
      return response(await upsertClassroomSubmission(context, identity.uid, body));
    }

    if (action === "classroom_submission_grade") {
      return response(await gradeClassroomSubmission(context, identity.uid, body));
    }

    if (action === "classroom_files") {
      return response(await loadClassroomFiles(context, identity.uid, body));
    }

    if (action === "classroom_file_add") {
      return response(await addClassroomFile(context, identity.uid, body), 201);
    }

    if (action === "classroom_file_delete") {
      return response(await deleteClassroomFile(context, identity.uid, body));
    }

    if (action === "classroom_attendance") {
      return response(await loadClassroomAttendance(context, identity.uid, body));
    }

    if (action === "classroom_attendance_mark") {
      return response(await markClassroomAttendance(context, identity.uid, body));
    }

    if (action === "classroom_lessons") {
      return response(await loadClassroomLessons(context, identity.uid, body));
    }

    if (action === "classroom_lesson_add") {
      return response(await addClassroomLesson(context, identity.uid, body), 201);
    }

    if (action === "classroom_lesson_delete") {
      return response(await deleteClassroomLesson(context, identity.uid, body));
    }

    if (action === "classroom_lesson_view") {
      return response(await viewClassroomLesson(context, identity.uid, body));
    }

    if (action === "classroom_challenges") {
      return response(await loadClassroomChallenges(context, identity.uid, body));
    }

    if (action === "classroom_challenge_create") {
      return response(await createClassroomChallenge(context, identity.uid, body), 201);
    }

    if (action === "classroom_challenge_claim") {
      return response(await claimClassroomChallenge(context, identity.uid, body));
    }

    if (action === "season_active") {
      return response(await loadActiveSeason(context, identity.uid));
    }

    if (action === "season_claim") {
      return response(await claimSeasonReward(context, identity.uid, body));
    }

    if (action === "classroom_grades") {
      return response(await loadClassroomGrades(context, identity.uid, body));
    }

    if (action === "classroom_calendar") {
      return response(await loadClassroomCalendar(context, identity.uid, body));
    }

    if (action === "classroom_analytics") {
      return response(await loadClassroomAnalytics(context, identity.uid, body));
    }

    if (action === "community_feed") {
      return response(await loadCommunityFeed(context, identity.uid, body));
    }

    if (action === "community_post_create") {
      return response(await createCommunityPost(context, identity.uid, body), 201);
    }

    if (action === "community_post_update") {
      return response(await updateCommunityPost(context, identity.uid, body));
    }

    if (action === "community_post_delete") {
      return response(await deleteCommunityPost(context, identity.uid, body));
    }

    if (action === "community_post_like") {
      return response(await toggleCommunityLike(context, identity.uid, body));
    }

    if (action === "community_post_react") {
      return response(await toggleCommunityReaction(context, identity.uid, body));
    }

    if (action === "community_post_insights") {
      return response(await loadCommunityInsights(context, identity.uid, body));
    }

    if (action === "content_report") {
      return response(await reportContent(context, identity.uid, body), 201);
    }

    if (action === "user_block_toggle") {
      return response(await toggleUserBlock(context, identity.uid, body));
    }

    if (action === "user_blocks_list") {
      return response(await loadBlockedUsers(context, identity.uid));
    }

    if (action === "dm_threads") {
      return response(await loadDmThreads(context, identity.uid));
    }

    if (action === "dm_messages") {
      return response(await loadDmMessages(context, identity.uid, body));
    }

    if (action === "dm_send") {
      return response(await sendDm(context, identity.uid, body), 201);
    }

    if (action === "dm_mark_read") {
      return response(await markDmRead(context, identity.uid, body));
    }

    if (action === "dm_delete") {
      return response(await deleteDm(context, identity.uid, body));
    }

    if (action === "dm_unread_count") {
      return response(await loadDmUnreadCount(context, identity.uid));
    }

    if (action === "cosmo_conversations") {
      return response(await loadCosmoConversations(context, identity.uid));
    }

    if (action === "cosmo_conversation_create") {
      return response(await createCosmoConversation(context, identity.uid, body), 201);
    }

    if (action === "cosmo_conversation_rename") {
      return response(await renameCosmoConversation(context, identity.uid, body));
    }

    if (action === "cosmo_conversation_archive") {
      return response(await archiveCosmoConversation(context, identity.uid, body));
    }

    if (action === "cosmo_conversation_delete") {
      return response(await deleteCosmoConversation(context, identity.uid, body));
    }

    if (action === "cosmo_search") {
      return response(await searchCosmoContent(context, identity.uid, body));
    }

    if (action === "cosmo_memory_settings_get") {
      return response(await loadCosmoMemorySettings(context, identity.uid));
    }

    if (action === "cosmo_memory_settings_set") {
      return response(await saveCosmoMemorySettings(context, identity.uid, body));
    }

    if (action === "cosmo_memory_items") {
      return response(await loadCosmoMemoryItems(context, identity.uid));
    }

    if (action === "cosmo_memory_item_delete") {
      return response(await deleteCosmoMemoryItem(context, identity.uid, body));
    }

    if (action === "mock_exam_subjects") {
      return response(await loadMockExamSubjects(context, identity.uid));
    }

    if (action === "mock_exam_start") {
      return response(await startMockExam(context, identity.uid, body), 201);
    }

    if (action === "mock_exam_score") {
      return response(await scoreMockExam(context, identity.uid, body));
    }

    if (action === "duel_create") {
      return response(await createKnowledgeDuel(context, identity.uid), 201);
    }

    if (action === "duel_join") {
      return response(await joinKnowledgeDuel(context, identity.uid, body));
    }

    if (action === "duel_state") {
      return response(await loadKnowledgeDuelState(context, identity.uid, body));
    }

    if (action === "duel_answer") {
      return response(await answerKnowledgeDuel(context, identity.uid, body));
    }

    if (action === "analytics_depth") {
      return response(await loadAnalyticsDepth(context, identity.uid, body));
    }

    if (action === "teacher_quizzes") {
      return response(await loadTeacherQuizzes(context, identity.uid, body));
    }

    if (action === "teacher_quiz_progress") {
      return response(await loadTeacherQuizProgress(context, identity.uid, body));
    }

    if (action === "admin_overview") {
      return response({ overview: await loadAdminOverview(context, identity.uid) });
    }

    if (action === "admin_queues") {
      return response(await loadAdminQueues(context, identity.uid));
    }

    if (action === "admin_essay_queue") {
      return response(await loadAdminEssayQueue(context, identity.uid, body));
    }

    if (action === "admin_essay_detail") {
      return response(await loadAdminEssayDetail(context, identity.uid, body));
    }

    if (action === "admin_essay_grade") {
      return response(await gradeAdminEssay(context, identity.uid, body));
    }

    if (action === "admin_payments_queue") {
      return response(await loadAdminPaymentsQueue(context, identity.uid, body));
    }

    if (action === "admin_payment_approve") {
      return response(await reviewAdminPayment(context, identity.uid, body, true));
    }

    if (action === "admin_payment_reject") {
      return response(await reviewAdminPayment(context, identity.uid, body, false));
    }

    if (action === "admin_store_orders_queue") {
      return response(await loadAdminStoreOrdersQueue(context, identity.uid, body));
    }

    if (action === "admin_store_order_review") {
      return response(await reviewAdminStoreOrder(context, identity.uid, body));
    }

    if (action === "admin_receipt") {
      return response(await loadAdminReceipt(context, identity.uid, body));
    }

    if (action === "admin_reports_queue") {
      return response(await loadAdminReportsQueue(context, identity.uid, body));
    }

    if (action === "admin_report_resolve") {
      return response(await resolveAdminReport(context, identity.uid, body));
    }

    if (action === "admin_broadcast") {
      return response(await broadcastAdminNotification(context, identity.uid, body), 201);
    }

    if (action === "admin_platform_settings") {
      return response(await loadAdminPlatformSettings(context, identity.uid));
    }

    if (action === "admin_maintenance_set") {
      return response(await setAdminMaintenance(context, identity.uid, body));
    }

    return genericFailure(400);
  } catch (error) {
    const message = error instanceof Error ? error.message : "";
    console.error("mobile-firebase-session failed", message || "unknown");
    // Do not expose tokens, claims, SQL, or server secrets in client responses.
    if (message === "firebase_token_algorithm_invalid" || message === "firebase_certificate_not_found" || message === "firebase_certificates_unavailable" || message === "firebase_subject_invalid" || message === "ERR_JWT_CLAIM_INVALID" || message === "ERR_JWS_SIGNATURE_VERIFICATION_FAILED") {
      return response({ error: "تعذر التحقق من جلسة Google. تأكد أن نسخة Android مرتبطة بنفس مشروع Firebase ثم حدّث التطبيق وحاول مرة أخرى." }, 401);
    }
    if (message === "firebase_email_not_verified") return response({ error: "أكد بريدك الإلكتروني في Google أولًا ثم سجّل الدخول مرة أخرى." }, 403);
    if (message === "identity_missing") return genericFailure(400);
    if (message === "ambiguous_legacy_email" || message === "identity_conflict") return response({ error: "تعذر ربط الحساب تلقائيًا. تواصل مع الدعم." }, 409);
    if (message === "quiz_not_owned" || message === "quiz_not_found") return genericFailure(404);
    if (message === "invalid_quiz" || message === "invalid_questions" || message === "invalid_attempt") return response({ error: "بيانات الاختبار أو المحاولة غير صالحة." }, 400);
    if (message === "attempt_save_failed") return response({ error: "تعذر حفظ المحاولة الآن. حاول مرة أخرى." }, 500);
    if (message === "invalid_game") return response({ error: "اللعبة غير معروفة." }, 400);
    if (message === "invalid_level") return response({ error: "مستوى اللعبة غير صالح." }, 400);
    if (message === "invalid_score") return response({ error: "نتيجة الجولة غير صالحة." }, 400);
    if (message === "mini_game_play_failed") return response({ error: "تعذر تسجيل الجولة دلوقتي. حاول مرة أخرى." }, 500);
    if (message === "mini_game_allowance_failed") return response({ error: "تعذر تحميل محاولاتك دلوقتي. حاول مرة أخرى." }, 500);
    if (message === "game_progress_failed") return response({ error: "تعذر تحميل تقدمك في اللعبة دلوقتي. حاول مرة أخرى." }, 500);
    if (message === "reward_award_failed") return response({ error: "تعذر تسجيل نجوم اللعبة دلوقتي. حاول مرة أخرى." }, 500);
    if (message === "invalid_star_amount") return response({ error: "عدد النجوم غير صالح." }, 400);
    if (message === "not_enough_stars") return response({ error: "معندكش نجوم كفاية للتحويل ده." }, 400);
    if (message === "reward_balance_failed" || message === "reward_exchange_failed") return response({ error: "تعذر تحديث النجوم دلوقتي. حاول مرة أخرى." }, 500);
    if (message === "invalid_profile") return response({ error: "بيانات البروفايل غير صالحة." }, 400);
    if (message === "invalid_quiz_cover") return response({ error: "صورة الغلاف دي مش من حسابك. ارفعها من جهازك وجرّب تاني." }, 400);
    if (message === "profile_update_failed") return response({ error: "تعذر حفظ بيانات البروفايل الآن." }, 500);
    if (message === "invalid_profile_image" || message === "invalid_profile_image_kind") return response({ error: "الصورة دي مش من حسابك، فمش هينفع تتحط على البروفايل. ارفع صورة من جهازك وجرّب تاني." }, 400);
    if (message === "unsupported_profile_image_type") return response({ error: "نوع الصورة مش مدعوم. اختر صورة JPG أو PNG أو WebP وجرّب تاني." }, 415);
    if (message === "profile_image_too_large") return response({ error: "الصورة كبيرة زيادة. اختر صورة أصغر أو قصّها وجرّب تاني." }, 413);
    if (message === "frame_not_owned") return response({ error: "الإطار ده مش في ممتلكاتك. هاته من المتجر الأول وبعدين جهّزه." }, 403);
    if (message === "invalid_frame") return response({ error: "الإطار ده مش متاح دلوقتي. اختر إطارًا تاني من اللي عندك." }, 400);
    if (message === "frame_equip_unavailable") return response({ error: "تجهيز الإطار لسه بيتفعّل على السيرفر. إطارك الحالي زي ما هو، جرّب تاني بعد شوية." }, 503);
    if (message === "quiz_frame_premium") return response({ error: "إطار بطاقات الاختبار ده للباقات المدفوعة. اشترك في باقة وفعّله على طول." }, 403);
    if (message === "quiz_frame_not_owned") return response({ error: "إطار بطاقات الاختبار ده مش في ممتلكاتك. هاته من المتجر الأول وبعدين جهّزه." }, 403);
    if (message === "invalid_quiz_frame") return response({ error: "إطار بطاقات الاختبار ده مش متاح دلوقتي. اختر إطارًا تاني." }, 400);
    if (message === "upload_url_failed") return response({ error: "تعذر تجهيز رفع الصورة. حاول مرة أخرى." }, 500);
    if (message === "public_quizzes_failed") return response({ error: "تعذر تحميل الاختبارات العامة الآن." }, 500);
    if (message === "notification_preferences_failed") return response({ error: "تعذر تحميل تفضيلات الإشعارات الآن." }, 500);
    if (message === "bookmarks_failed") return response({ error: "تعذر تحديث المحفوظة الآن. حاول مرة أخرى." }, 500);
    if (message === "bookmark_quiz_missing") return response({ error: "الاختبار غير محدد." }, 400);
    if (message === "bookmark_quiz_not_found") return response({ error: "الاختبار ده لم يعد موجودًا." }, 404);
    if (message === "notifications_failed") return response({ error: "تعذر تحديث الإشعارات الآن. حاول مرة أخرى." }, 500);
    if (message === "notification_missing") return response({ error: "الإشعار غير محدد." }, 400);
    if (message === "admin_required") return response({ error: "الصلاحية الإدارية مطلوبة." }, 403);
    if (message === "admin_overview_failed") return response({ error: "تعذر تحميل مؤشرات الإدارة الآن." }, 500);
    if (message in PARITY_ERROR_STATUS) return parityFailure(message);
    if (message.startsWith("rpc_refused:")) return parityFailure("conflict");
    if (message === "identity_resolution_failed" || message === "users_lookup_failed" || message === "users_email_lookup_failed" || message === "profile_load_failed" || message === "profile_not_found") return response({ error: "تم التحقق من Google، لكن تعذر ربط الحساب بملف QuizSpace. حاول مرة أخرى بعد لحظات." }, 503);
    if (message === "users_insert_failed") return response({ error: "تم اختيار الحساب، لكن تعذر إنشاء ملف QuizSpace. حاول مرة أخرى." }, 503);
    if (message === "server_configuration_missing") return genericFailure(503);
    return genericFailure(500);
  }
});