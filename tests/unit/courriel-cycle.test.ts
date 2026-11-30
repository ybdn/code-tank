import { describe, expect, it } from 'vitest'
import { courrielExpiration } from '../../server/utils/courriel'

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
