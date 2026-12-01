// Publication des résultats (story 5.5, SPECS § 7 et § 8) : le Boss de la campagne (404 sinon), juge ou joueur, fait passer prete à
// publiee. Ordre : JSON (415), Boss (404), puis publier_campagne avec le JWT du Boss, qui tient toutes les gardes (campagne vivante,
// compte actif, prete, votes verrouillés du juge) et pose publiee_le seule. Refus de la base : 409. Le site constate la publication :
// l'e-mail de résultats part ensuite, sans retenir la réponse (prevenirResultats ne lève jamais).
export default defineEventHandler(async (event) => {
  exigerJson(event)
  const { client, campagne } = await campagneDuBoss(event)
  const { error } = await client.rpc('publier_campagne', { p_campagne: campagne.id })
  if (error) erreurCampagne(error, 'Publication des résultats :', 'Les résultats ne peuvent pas être publiés pour le moment. Réessaie dans un instant.')
  event.waitUntil(prevenirResultats(event, campagne.id))
  return { statut: 'publiee' as const }
})
