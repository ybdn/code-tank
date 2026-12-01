// Verrouillage des votes du Boss juge (story 5.2, SPECS § 7) : Boss (404), JSON (415), puis verrouiller_votes avec le JWT du Boss,
// qui tient toutes les gardes (juge, compte actif, campagne prete et vivante, un vote par dépôt noté par le jury). Refus : 409.
// Ensuite, depots_du_boss lui montre les notes, verdicts et répliques du jury. Réponse : l'instant du verrouillage.
export default defineEventHandler(async (event) => {
  const { client, campagne } = await campagneDuBoss(event)
  exigerJson(event)
  const { data, error } = await client.rpc('verrouiller_votes', { p_campagne: campagne.id })
  if (error) erreurCampagne(error, 'Verrouillage des votes :', 'Les votes ne peuvent pas être verrouillés pour le moment. Réessaie dans un instant.')
  return { verrouille_le: data as string }
})
