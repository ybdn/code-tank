import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { VERSION_CHARTE } from '../../shared/utils/compte'

const lire = (f: string) => readFileSync(new URL(`../../content/${f}.md`, import.meta.url), 'utf8')

describe('textes légaux', () => {
  it('la charte porte la version enregistrée avec chaque compte', () => {
    expect(lire('charte')).toContain(`Version du ${VERSION_CHARTE}`)
  })
  it.each(['cgu', 'mentions-legales'])('%s porte une date de version', (f) => {
    expect(lire(f)).toMatch(/Version du \d{4}-\d{2}-\d{2}/)
  })
  it('la charte ne parle plus d\'organisateur ni de concours', () => {
    expect(lire('charte')).not.toMatch(/organisateur|émission|concours/i)
  })
})
