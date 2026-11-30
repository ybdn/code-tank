// Suppression du compte de la personne connectée, à effet immédiat (story 6.4, FR5) : la session est vérifiée, puis effacerCompte
// vide la base (supprimer_compte), efface les fichiers rendus et supprime l'utilisateur Auth. Le corps doit confirmer.
export default defineEventHandler(async (event) => {
  exigerJson(event)
  const { client, user } = await utilisateurVerifie(event)
  const corps = await readBody(event).catch(() => null)
  if (corps?.confirmation !== true) throw createError({ statusCode: 400, message: 'Confirme la suppression de ton compte.' })
  try {
    await effacerCompte(event, user.id)
  } catch (e) {
    console.error('Suppression du compte :', (e as { code?: string }).code ?? 'sans code')
    throw createError({ statusCode: 500, message: 'Ton compte ne peut pas être supprimé pour le moment. Réessaie dans un instant.' })
  }
  // Les cookies de session partent ; le jeton n'est de toute façon plus valable, l'utilisateur n'existe plus.
  await client.auth.signOut({ scope: 'local' }).catch(() => {})
  return { ok: true }
})
