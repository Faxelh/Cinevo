// Cinevo Pro : se connecter (ou demander un nouveau mot de passe) avec son nom d'utilisateur.
// L'e-mail du membre ne sort jamais d'ici avant que le mot de passe soit juste. Les essais sont comptés dans la base.
const BASE = Deno.env.get('SUPABASE_URL')!

function key(set: string, legacy: string): string {
  try {
    const all = JSON.parse(Deno.env.get(set) ?? '{}')
    const found = all['default'] ?? Object.values(all)[0]
    if (found) return String(found)
  } catch { /* ancien format */ }
  return Deno.env.get(legacy) ?? ''
}

const SECRET = key('SUPABASE_SECRET_KEYS', 'SUPABASE_SERVICE_ROLE_KEY')
const PUBLIC = key('SUPABASE_PUBLISHABLE_KEYS', 'SUPABASE_ANON_KEY')

const answer = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' } })

async function send(path: string, apikey: string, body: unknown): Promise<[number, Record<string, unknown>]> {
  const headers: Record<string, string> = { apikey, 'Content-Type': 'application/json' }
  // Seules les anciennes clés sont des jetons à répéter ici.
  if (apikey.startsWith('ey')) headers.Authorization = `Bearer ${apikey}`
  const reply = await fetch(BASE + path, { method: 'POST', headers, body: JSON.stringify(body) })
  const value = await reply.json().catch(() => ({}))
  return [reply.status, value ?? {}]
}

async function print(text: string): Promise<string> {
  const hash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode('cinevo|' + text))
  return [...new Uint8Array(hash)].map((b) => b.toString(16).padStart(2, '0')).join('')
}

Deno.serve(async (request) => {
  if (request.method !== 'POST') return answer(405, { error_code: 'method' })
  try {
    const text = await request.text()
    if (text.length > 2000) return answer(400, { error_code: 'invalid_credentials' })
    const { op, handle, password } = JSON.parse(text)
    if (typeof handle !== 'string' || (op !== 'recover' && (typeof password !== 'string' || !password))) {
      return answer(400, { error_code: 'invalid_credentials' })
    }
    const address = (request.headers.get('x-forwarded-for') ?? '').split(',')[0].trim()
    const [status, found] = await send('/rest/v1/rpc/cinevo_identify', SECRET, { who: handle, origin_: await print(address) })
    if (status !== 200) {
      console.error('identify', status)
      return answer(500, { error_code: 'server' })
    }
    if (found.error === 'patience') return answer(429, { error_code: 'over_request_rate_limit' })
    if (op === 'recover') {
      // Même réponse que la personne existe ou non.
      if (found.email) await send('/auth/v1/recover', PUBLIC, { email: found.email })
      return answer(200, {})
    }
    // Nom inconnu : on interroge quand même le serveur, pour que la durée ne le trahisse pas.
    const [code, session] = await send('/auth/v1/token?grant_type=password', PUBLIC, { email: found.email ?? 'personne@cinevo.invalid', password })
    if (code === 200 && found.email && session.access_token) return answer(200, session)
    if (code === 429) return answer(429, { error_code: 'over_request_rate_limit' })
    // « E-mail à confirmer » n'est dit par le serveur qu'après un mot de passe juste.
    return answer(400, { error_code: session.error_code === 'email_not_confirmed' ? 'email_not_confirmed' : 'invalid_credentials' })
  } catch (error) {
    console.error('connexion', error instanceof Error ? error.name : 'erreur')
    return answer(400, { error_code: 'invalid_credentials' })
  }
})
