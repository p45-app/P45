# P45 for iPhone

P45 er en uavhengig SwiftUI-app for en norsk 2021 Hyundai IONIQ 5 Project 45 med europeisk myHyundai-konto. Appen viser blant annet batteri, rekkevidde, posisjon og dørstatus og kan styre låsing, klima og ladegrenser. Demomodus kan brukes uten bil.

## Installer med Xcode

1. Åpne `OpenBlue.xcodeproj` på en Mac med Xcode. Appen krever iOS 17 eller nyere.
2. Velg ditt eget Team under Signing & Capabilities for både OpenBlue og P45Widgets. Bruk samme Team og bundle-ID ved oppdatering. Ved behov for en personlig bundle-ID, sett prosjektverdien `P45_APP_BUNDLE_ID` slik at widgeten og App Group følger samme identitet.
3. Koble til en opplåst iPhone, velg OpenBlue og iPhonen i Xcode, og trykk ⌘R.
4. Åpne P45 før du legger til widgeten. Ved oppdatering fra 0.12.2, fjern den gamle widgeten og legg til P45 på nytt.

[Automatisk fornyelse av utviklersigneringen på Mac](AUTOMATISK_SIGNERING.md)

## Widget

Oppdateringspilen henter status. «Unlock» eller «Lock» åpner bilsiden. Når låsestatusen er gammel eller ukjent, står det «Open car». Trykk på låseraden i appen for å utføre handlingen. Opplåsing av en ekte bil krever enhetsautentisering. Låssymbolet viser siste rapporterte tilstand, og et spørsmålstegn vises mens en låseendring venter på bekreftelse. Klimafavorittene er tilgjengelige i widgeten.

Versjon 0.15.0 (bygg 29) har språkvalg (norsk og engelsk), eget valg for klokkeformat, enheter og valgfritt varsel ett døgn før signeringen utløper. Kjør signeringsoppsettet fra denne versjonen for å synkronisere fornyelsesinnstillingene med Mac-en. Historiske endringsnotater gjelder sine respektive versjoner. Tredjepartskilder og bildehenvisninger er dokumentert i [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES).
