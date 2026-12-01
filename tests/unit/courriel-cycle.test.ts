import { describe, expect, it } from 'vitest'
import { courrielBlocage, courrielSignalement, courrielDeblocage, courrielEntree, courrielExpiration, courrielInactivite, courrielRappel, courrielRetablissement, courrielSuspension } from '../../server/utils/courriel'

describe('e-mail « campagne expirée »', () => {
  it('objet préfixé ; le Boss et le participant lisent chacun leur texte, sans lien', () => {
    const boss = courrielExpiration('Mon défi', true)
    const candidat = courrielExpiration('Mon défi', false)
    expect(boss.sujet).toBe('Code Tank — Mon défi : la campagne a expiré')
    expect(candidat.sujet).toBe(boss.sujet)
    expect(boss.texte).toContain('Ta campagne « Mon défi »')
    expect(boss.texte).toContain('nouvelle campagne')
    expect(candidat.texte).toContain('Ton archive de code est effacée')
    expect(boss.texte + candidat.texte).not.toMatch(/https?:\/\//)
  })
  it('un titre à retours à la ligne ne casse pas l\'objet', () => {
    expect(courrielExpiration('A\r\nBcc: autre@example.org\u2028B', false).sujet).not.toMatch(/[\r\n\u2028]/)
  })
})

describe('e-mail de rappel du Boss', () => {
  const date = '2026-12-05T10:00:00Z'
  const rappel = (etape: Parameters<typeof courrielRappel>[3]) => courrielRappel('https://code-tank.ybdn.io/', 'mon-defi', 'Mon défi', etape, date)
  it('objet préfixé, date à l\'heure de Paris, un seul lien vers l\'espace du Boss sans double slash', () => {
    const { sujet, texte } = rappel('publier')
    expect(sujet).toBe('Code Tank — Mon défi : plus que 3 jours avant l\'échéance')
    expect(texte).toContain('5 décembre 2026')
    expect(texte).toContain('11:00')
    expect(texte.match(/https?:\/\/\S+/g)).toEqual(['https://code-tank.ybdn.io/boss/mon-defi'])
  })
  it.each([
    ['lancer', 'Lance la délibération'],
    ['deliberation', 'La délibération est en cours'],
    ['voter', 'verrouille tes votes'],
    ['publier', 'relis les répliques puis publie'],
  ] as const)('étape %s : ce qui reste à faire', (etape, extrait) => {
    expect(rappel(etape).texte).toContain(extrait)
  })
})

describe('e-mail « suppression dans 30 jours sans connexion »', () => {
  it('objet préfixé, délai de 30 jours, un seul lien vers Mon compte sans double slash', () => {
    const { sujet, texte } = courrielInactivite('https://code-tank.ybdn.io/')
    expect(sujet).toBe('Code Tank — ton compte sera supprimé dans 30 jours')
    expect(texte).toContain('30 jours')
    expect(texte).toContain('24 mois')
    expect(texte).toContain('candidat supprimé')
    expect(texte.match(/https?:\/\/\S+/g)).toEqual(['https://code-tank.ybdn.io/compte'])
  })
})

describe('e-mail « Tu es dans Code Tank »', () => {
  it('objet fixe, motif de ybdn dans le corps, aucun lien', () => {
    const { sujet, texte } = courrielEntree('Premier lot de la liste d\'attente')
    expect(sujet).toBe('Tu es dans Code Tank')
    expect(texte).toContain('Motif de ybdn : Premier lot de la liste d\'attente')
    expect(texte).not.toMatch(/https?:\/\//)
  })
  it('un motif à retours à la ligne ne touche pas l\'objet', () => {
    expect(courrielEntree('A\r\nBcc: autre@example.org').sujet).toBe('Tu es dans Code Tank')
  })
})

describe('e-mails de suspension et de rétablissement', () => {
  it('suspension : motif dans le corps, recours support@ybdn.io, aucun lien', () => {
    const { sujet, texte } = courrielSuspension('Code copié')
    expect(sujet).toBe('Ton compte Code Tank est suspendu')
    expect(texte).toContain('Motif de ybdn : Code copié')
    expect(texte).toContain('support@ybdn.io')
    expect(texte).not.toMatch(/https?:\/\//)
  })
  it('rétablissement : motif dans le corps, un motif à retours à la ligne ne touche pas l\'objet', () => {
    const { sujet, texte } = courrielRetablissement('Erreur\r\nBcc: autre@example.org')
    expect(sujet).toBe('Ton compte Code Tank est rétabli')
    expect(texte).toContain('Motif de ybdn : Erreur')
  })
})

describe('e-mails de blocage et de déblocage d\'une campagne', () => {
  it('blocage : titre et motif dans le corps, recours support@ybdn.io, aucun lien', () => {
    const { sujet, texte } = courrielBlocage('Mon défi', 'Contenu contraire à la charte')
    expect(sujet).toBe('Ta campagne Code Tank est bloquée')
    expect(texte).toContain('« Mon défi »')
    expect(texte).toContain('Motif de ybdn : Contenu contraire à la charte')
    expect(texte).toContain('support@ybdn.io')
    expect(texte).not.toMatch(/https?:\/\//)
  })
  it('déblocage : motif dans le corps, un titre à retours à la ligne ne touche pas l\'objet', () => {
    const { sujet, texte } = courrielDeblocage('A\r\nBcc: autre@example.org', 'Erreur de ybdn')
    expect(sujet).toBe('Ta campagne Code Tank est débloquée')
    expect(texte).toContain('Motif de ybdn : Erreur de ybdn')
  })
})

describe('e-mail « suite d\'un signalement »', () => {
  it('titre et décision dans le corps, objet fixe, aucun lien', () => {
    const { sujet, texte } = courrielSignalement('Mon défi', 'Campagne bloquée')
    expect(sujet).toBe('Suite de ton signalement sur Code Tank')
    expect(texte).toContain('« Mon défi »')
    expect(texte).toContain('Décision de ybdn : Campagne bloquée')
    expect(texte).not.toMatch(/https?:\/\//)
  })
})
