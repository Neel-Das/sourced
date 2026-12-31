# Before the App Store

What is left to do, checked against Apple's
[App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)
and [upcoming requirements](https://developer.apple.com/news/upcoming-requirements/)
on 29 December 2026.

## Must be done

- **Join the Apple Developer Program** (paid), and set a team and a bundle
  identifier you own.
- **Publish the privacy policy** at a public URL and add it in App Store Connect
  and inside the app (5.1.1). `privacy.md` still needs a contact.
- **Fill in the privacy label** to match `PrivacyInfo.xcprivacy`: Search History,
  linked, used for app functionality, not for tracking. Sourced itself collects
  nothing, but the research databases, and the AI a reader connects, receive the
  question and may keep it.
- **Screenshots** of the app in use, not just the title screen (2.3.3), for
  iPhone and iPad, plus an app icon, description and age rating answers.
- **Build with Xcode 26 or later** and an iOS 26 or later SDK.

## Permission to use an AI (5.1.2(i))

Apps must say clearly where personal data is shared with third parties,
"including with third-party AI", and get explicit permission first. The app does:
`AIPermissionView` names the company and what it gets, and nothing is sent until
the reader taps Allow. Point this out in the review notes.

Paper breakdowns written by Apple's on-device model send nothing, so they need no
permission. Apple's acceptable use rules bar dangerous wrong answers about health,
which is why each sentence is checked against the paper and dropped if it fails.

## Health content (1.4.1)

Medical apps that could give inaccurate information may be reviewed more
closely, and should remind people to check with a doctor before making medical
decisions. The app does this in Settings, and syntheses link each claim to a
paper. Be ready to explain the ranking and the sources in the review notes. Don't
describe the app as giving medical advice or diagnosis.

## Encryption question

The app uses only encryption that is built into iOS: HTTPS, the Keychain and
hashing. Apple says such use is typically exempt from uploading export
documents. If that is still true at submission, set
`ITSAppUsesNonExemptEncryption` to `NO` in `ios/project.yml` to answer the
question once. This is a legal declaration, so make it yourself.

## Connected AI accounts

- **ChatGPT.** OpenAI describes using a ChatGPT plan as being for open-source
  apps. The repository is public but has no licence, so it is not open source
  yet. Choose a licence, and read OpenAI's current terms for an app distributed
  through the App Store. If they don't fit, ship without
  this option.
- **API keys.** A key from any AI company works. Anthropic does not let other apps
  use Claude.ai sign-in or plan limits, so Claude is by key only.
- **Gemini.** Google's API terms have rules for apps used by under-18s, and for
  readers in the EEA, Switzerland and the UK. Read them when setting the age
  rating, or leave Gemini out of the list.
- Reviewers will need a way to try both (2.1): a test account and key, or clear
  notes that they are optional and the app works without them.

## Content rights (5.2.2)

- Check that each database's terms allow this use at the traffic you expect:
  PubMed, OpenAlex, Semantic Scholar, Europe PMC and Unpaywall.
- The bundled papers were checked as CC BY or CC0 when the set was built. The
  exact licence version isn't recorded, so the app links to each paper instead.
