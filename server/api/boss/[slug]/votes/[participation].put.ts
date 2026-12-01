// Vote du Boss juge sur un dépôt (story 5.2, SPECS § 7, AD-9) : note de 0 à 10 et commentaire facultatif, créés ou remplacés tant
// que ses votes ne sont pas verrouillés. Ordre : forme uuid de la participation (404), Boss (404), JSON (415), corps (400 : note
// entière, commentaire texte ou absent), puis voter avec le JWT du Boss, qui tient toutes les gardes (juge, compte actif, étape,
// campagne vivante, dépôt de la campagne, verrouillage). Refus de la base : 409 ; dépôt hors de la campagne : 404.
// Réponse : la note et le commentaire rangés (espaces de bord retirés, vide : null).
export default defineEventHandler(async (event) => {
  const participation = getRouterParam(event, 'participation', { decode: true }) ?? ''
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(participation)) throw createError({ statusCode: 404, message: 'Dépôt introuvable.' })
  const { client, campagne } = await campagneDuBoss(event)
  exigerJson(event)
  const c = await readBody(event).catch(() => null) ?? {}
  if (!Number.isSafeInteger(c.note)) throw createError({ statusCode: 400, message: 'Note refusée : un entier de 0 à 10.' })
  if (c.commentaire != null && typeof c.commentaire !== 'string') throw createError({ statusCode: 400, message: 'Le commentaire est un texte.' })
  // Hors de l'intervalle d'un integer, la base lèverait une erreur de type (500) : la note devient -1, que voter refuse en 409.
  const note = Math.abs(c.note) <= 1000 ? c.note as number : -1
  const { data, error } = await client.rpc('voter', {
    p_campagne: campagne.id, p_participation: participation, p_note: note, p_commentaire: c.commentaire == null ? '' : texteRecu(c.commentaire),
  })
  if (error) erreurCampagne(error, 'Vote du Boss :', 'Le vote ne peut pas être enregistré pour le moment. Réessaie dans un instant.')
  return data as { note: number; commentaire: string | null }
})
