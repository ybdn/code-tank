// Décision du Boss juge (story 5.4, SPECS § 7) : départage ou disqualification d'un dépôt, avec sa justification publique.
// Ordre : Boss (404), JSON (415), corps { participation, type, justification } en textes (400), forme uuid (404), puis enregistrer_decision avec le JWT du
// Boss, qui tient toutes les gardes (juge, compte actif, campagne prete et vivante, votes verrouillés, égalité ou manipulation).
// Refus de la base : 409 ; dépôt hors de la campagne : 404. Réponse : la décision rangée.
export default defineEventHandler(async (event) => {
  const { client, campagne } = await campagneDuBoss(event)
  exigerJson(event)
  const c = await readBody(event).catch(() => null) ?? {}
  if (typeof c.participation !== 'string' || typeof c.type !== 'string' || typeof c.justification !== 'string') throw createError({ statusCode: 400, message: 'Décision refusée : une participation, un type et une justification en texte.' })
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(c.participation)) throw createError({ statusCode: 404, message: 'Dépôt introuvable.' })
  const { data, error } = await client.rpc('enregistrer_decision', {
    p_campagne: campagne.id, p_participation: c.participation, p_type: c.type, p_justification: texteRecu(c.justification),
  })
  if (error) erreurCampagne(error, 'Décision du Boss :', 'La décision ne peut pas être enregistrée pour le moment. Réessaie dans un instant.')
  return data as { type: string; justification: string }
})
