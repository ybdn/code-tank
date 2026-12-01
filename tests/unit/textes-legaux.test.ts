import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { VERSION_CHARTE } from '../../shared/utils/compte'

const lire = (f: string) => readFileSync(new URL(`../../content/${f}.md`, import.meta.url), 'utf8')

describe('textes légaux', () => {
  it.each(['charte', 'cgu', 'mentions-legales'])('%s porte la date de version', (f) => {
    expect(lire(f)).toContain(`Version du ${VERSION_CHARTE}`)
  })
  it('la charte ne parle plus d\'organisateur ni de concours', () => {
    expect(lire('charte')).not.toMatch(/organisateur|émission|concours/i)
  })
})
