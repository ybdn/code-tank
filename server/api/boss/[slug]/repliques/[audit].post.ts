// Relecture d'une réplique (story 5.3, SPECS § 6) : le Boss la masque ou la démasque, sans toucher aux notes et sans régénération.
// Ordre : forme uuid de l'audit (404), Boss (404), JSON (415), corps { masquee: booléen } (400), puis regler_replique avec le JWT du
// Boss, qui tient toutes les gardes (compte actif, campagne vivante, prete, votes verrouillés du juge, audit de la campagne).
// Refus de la base : 409 ; audit hors de la campagne : 404. Réponse : l'état rangé.
export default defineEventHandler(async (event) => {
  const audit = getRouterParam(event, 'audit', { decode: true }) ?? ''
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(audit)) throw createError({ statusCode: 404, message: 'Réplique introuvable.' })
  const { client, campagne } = await campagneDuBoss(event)
  exigerJson(event)
  const c = await readBody(event).catch(() => null) ?? {}
  if (typeof c.masquee !== 'boolean') throw createError({ statusCode: 400, message: 'Réglage refusé : masquee vaut true ou false.' })
  const { data, error } = await client.rpc('regler_replique', { p_campagne: campagne.id, p_audit: audit, p_masquee: c.masquee })
  if (error) erreurCampagne(error, 'Réglage d\'une réplique :', 'La réplique ne peut pas être réglée pour le moment. Réessaie dans un instant.')
  return { masquee: data as boolean }
})
