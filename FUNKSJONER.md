# P45 0.12.2

Widgetkontroller er lagt til. Liten: lås og valgt sommer-/vinterfavoritt.
Mellomstor: lås og begge favoritter; Stopp vises når klima er rapportert på.
Opplåsing åpner appen og krever Face ID/skjermkode. Eldre data oppdateres først.
Widgeten får ikke nøkler; hovedappens App Intents utfører kommandoene.
100 simulerte/logikktester består. Native bygging og widget-/biloppførsel må
bekreftes på Mac/iPhone. Se WIDGET.md for oppsett og teststeg.

## Tidligere funksjonsoversikt

# P45 0.11.0

Widget for liten/mellomstor hjemskjermflate og låseskjerm er implementert.
Den viser siste rapporterte batteri, rekkevidde og lading, og åpner P45 ved trykk.
Delingen er lokal via App Groups; widgeten har ingen konto-/Hyundai-nøkler.
Les WIDGET.md om de to signeringsmålene og AltStore-installasjon.
Åtte nye widgettester består. Native bygging, layout og signering må fortsatt
kontrolleres på Mac/iPhone. Fornyelse av innlogging og tidligere endringer er beholdt.

## Tidligere funksjonsoversikt

# P45 0.10.0

Automatisk fornyelse av innlogging er lagt til, med fornyelsesnøkler i Nøkkelring.
Én ny innlogging trengs etter oppdatering fra eldre versjoner. Nettverksfeil
beholder nøklene; avvist innlogging åpner innloggingsskjermen. Bilkommandoer
sendes ikke på nytt automatisk.

Ved åpning etter ti minutters pause hentes lagret status, deretter én fersk
avlesning hvis statusen er minst fem minutter gammel. Kortere appbytter leser
cache. Manuell og automatisk avlesning samles hvis de overlapper.
Tidligere design, bilder, kilometerstand, klima og avreiseplan er beholdt.
66 logikk-/simulerte tester består. Full native bygging og ekte Hyundai-fornyelse
må fortsatt kontrolleres på Mac/iPhone. Se OPPDATERING.txt og README.md.

## Tidligere funksjonsoversikt

# P45 0.9.2

Hjemskjermen viser kilometerstand mellom klima- og ladeikonene. De små
klokkene er fjernet. Bilbildet og innloggingsbildet får myke kanter på alle
fire sider, og innloggingen har ikke lenger avrundet appikonramme.
Trykk på bilbildet for beholdt dør-/lukestatus. Ni relevante tester består.
Full Xcode-bygging og visuell kontroll krever fortsatt Mac/iPhone.

## Tidligere funksjonsoversikt

# P45 0.9.1

Bilens seks dør-/lukesensorer styrer gruppene i den vedlagte SVG-en.
Åpne deler vises turkis; lukkede grupper skjules. Ukjent status vises med ?
og detaljtekst. Alle seks åpninger kan vises samtidig. SVG-en er én fil og
tegnes direkte i SwiftUI, med klima til venstre og lading til høyre.
Demovisningen lar deg velge åpninger uavhengig eller åpne alle.

Bilbildet, låsing, klima, ladegrenser, posisjon og avreiseplan er beholdt.
Seks nye tester består, inkludert alle 64 kombinasjoner fra samme SVG.
Full native bygging og visuell verifikasjon krever Mac/iPhone.
Se OPPDATERING.txt for installasjon og README.md for tekniske detaljer.

## Tidligere funksjonsoversikt

# P45 0.8.2

Planlagt klima er implementert under Klima → Avreiseplan: to avreiseplaner,
norsk klokkeslett, ukedager, temperatur og avising. PIN-autorisert lagring
bevarer den andre konfigurerte planen og ladevalgene. Bekreftelse krever at
planen kan leses tilbake fra Hyundai. Simulerte transport- og tilstandstester er kjørt;
faktisk støtte og forvarming på bilen må fortsatt bekreftes.

Full bruksanvisning står i OPPDATERING.txt. README.md beskriver implementering,
verifikasjon og tidligere endringer.

## Tidligere versjoner

# P45 0.5

Gjeldende funksjoner og testoppskrift står i README.md og OPPDATERING.txt.

# P45 0.4 — gjeldende status

Fire faste faner uten rulleflater, kompakte statusdetaljer og lokalt lagrede sommer-/vinterpresets er implementert. Ratt-/speil-/bakrutevarme er lagt til i EU-payloaden og må testes på bilen. Setevarme/-kjøling er ikke implementert. Se README.md og OPPDATERING.txt.

## Historisk oversikt

# P45 — funksjoner og neste steg

Målet er en selvstendig iPhone-app inspirert av Open Blue. Norsk bil, europeisk konto og iOS gjør at funksjonsstøtte må kontrolleres separat fra den kanadiske Android-appen.

| Funksjon | Status og neste steg |
| --- | --- |
| myHyundai-innlogging, batteri og lås/lås opp | Brukeren har bekreftet at dette fungerer på norsk P45. Behold som grunnlag for videre arbeid. |
| Hjemskjerm og profilering | Ny hjemskjerm, P45-navn og appikon i 0.2. Visuelt resultat gjenstår å verifisere på telefon. |
| Detaljert bilmodell | Erstattet med genererte stillbilder foran/bak i 0.3, etter brukerens ønske. Ingen falsk fremstilling av faktiske åpne dører eller sanntidsbilder. |
| Klima og avriming | Klimastart er bekreftet av brukeren i myHyundai. Stopp fra P45 må testes mens klima faktisk er på; tidligere stoppforsøk skjedde etter stopp i myHyundai. 0.3 legger til tydelig status og oppfriskning. |
| Ladegrenser AC/DC | Brukeren rapporterer at ladegrenser fungerer. |
| Posisjon på kart | Brukeren rapporterer at posisjon fungerer. |
| Horn og lys | Må implementeres og testes med europeisk protokoll. |
| Fjernstyrt ladeluke | Må undersøkes for bil og API. Ingen garanti basert på mekanisk elektrisk luke. |
| Setevarme/-kjøling og rattvarme | Fysisk utstyr er ikke bevis for fjernstyring. Krever bekreftet europeisk API-støtte og korrekte kapabiliteter. |
| Fjernkamera/omgivelsesbilder | Bilens 360-kamera betyr ikke automatisk at bilder kan hentes eksternt. Krever egen kompatibilitetskontroll. |
| Batteriforvarming | Avhenger av bilens programvare og hva Hyundai tilbyr eksternt. Kan ikke aktiveres bare ved å lage en bryter i appen. |
| Ladere i nærheten | Ny europeisk/norsk datakilde må velges og integreres; den kanadiske ladetjenesten kan ikke kopieres direkte. |
| Betaling, effekt, pris og ladehistorikk fra offentlige ladere | Krever støtte fra ladeoperatør/tjeneste. Ikke tilgjengelig fra bilens batteriprosent alene. |
| Turplanlegging med ladestopp | Egen europeisk ruteløsning og kjøretøymodell må integreres. Ikke implementert ennå. |
| Varsler og widget | Eget iOS-arbeid. iOS tillater ikke garantert bakgrunnspolling på faste intervaller. |
| Automatisk fornyelse av innlogging | Må implementeres for bedre daglig bruk; i dag må man logge inn igjen når tokenet utløper. |

## Anbefalt rekkefølge

1. Verifiser 0.2-visningen på telefon og klima, ladegrenser og posisjon på bilen.
2. Forbedre klima-/ladeskjermene, lokale favoritter og automatisk tokenfornyelse.
3. Implementer horn/lys og kapabilitetsstyring. Vis bare kontroller som har bekreftet støtte.
4. Bygg ladersøk, deretter turplanlegging med relevant europeisk datakilde.
5. Undersøk kamera, fjernstyrte seter og batteriforvarming som separate kompatibilitetsoppgaver.

Ikke legg kontodetaljer, PIN, VIN eller tokens i feilrapporter. En feilmelding med trinn og numerisk kode er tilstrekkelig for første feilsøking.
