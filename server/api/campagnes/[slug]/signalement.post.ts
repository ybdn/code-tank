// Signalement par signaler, avec le JWT de l'appelant (story 7.1) : la fonction revérifie que la campagne lui est visible (sinon 404),
// le compte actif, le motif (1 à 500 caractères, 409) et la limite par compte (429). Le lien est posé par la base, jamais reçu.
export default defineEventHandler(async (event) => {
  const { client, id } = await campagneDeLInscrit(event)
  const corps = await readBody(event).catch(() => null)
  const { error } = await client.rpc('signaler', { p_campagne: id, p_motif: texteRecu(corps?.motif) })
  if (error) erreurCampagne(error, 'Signalement :', 'Le signalement a échoué. Réessaie dans un instant.')
  return { ok: true }
})
