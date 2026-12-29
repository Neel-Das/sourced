# Before the App Store

What is left to do, checked against Apple's
[App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)
and [upcoming requirements](https://developer.apple.com/news/upcoming-requirements/)
on 29 December 2026.

## Must be done

- **Host the server.** The app points at `http://localhost:8077` unless built
  with `SOURCED_API_URL`. It needs a public HTTPS address: iOS blocks plain HTTP
  except on the local network. The back end must be on during review (2.1). It
  has no rate limiting or authentication of its own, so add some before the
  address is public, or anyone can spend the AI budget.
- **Join the Apple Developer Program** (paid), and set a team and a bundle
  identifier you own.
- **Ask before sending questions to an AI service.** Guideline 5.1.2(i) requires
  apps to say clearly where personal data is shared with third parties,
  "including with third-party AI", and to get explicit permission first. A
  health question can be personal. The app explains this under Settings,
  Privacy, but does not ask for permission. This is the likeliest rejection.
- **Publish the privacy policy** at a public URL and add it in App Store Connect
  and inside the app (5.1.1). `privacy.md` is a draft with three gaps marked in
  bold: the AI service, how long logs are kept, and a contact.
- **Fill in the privacy label** to match `PrivacyInfo.xcprivacy`: Search History,
  linked, used for app functionality, not for tracking. It counts as collected
  and linked because the server log keeps the question beside the internet
  address. If the server stops logging both, revisit the label and the manifest.
- **Screenshots** of the app in use, not just the title screen (2.3.3), for
  iPhone and iPad, plus an app icon, description and age rating answers.
- **Build with Xcode 26 or later** and an iOS 26 or later SDK.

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
  through the App Store with a hosted server. If they don't fit, ship without
  this option.
- **Claude.** Anthropic does not let other apps use Claude.ai sign-in or plan
  limits. Only the reader's own API key is allowed, which is what the app offers.
- Reviewers will need a way to try both (2.1): a test account and key, or clear
  notes that they are optional and the app works without them.

## Content rights (5.2.2)

- Check that each database's terms allow this use at the traffic you expect:
  PubMed, OpenAlex, Semantic Scholar, Europe PMC and Unpaywall.
- The bundled papers were checked as CC BY or CC0 when the set was built. The
  exact licence version isn't recorded, so the app links to each paper instead.
