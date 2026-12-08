# Crunch Privacy and Security

## What stays on your Mac

Crunch stores your boards, images, notes, settings and backups in `~/Library/Application Support/Crunch`. To find that folder, choose **File › Show Library in Finder**. Crunch works offline and has no account, cloud sync, analytics, advertising, telemetry or automatic crash reporting. We don’t receive a copy of your library.

Your library is yours to copy or export with **Settings › Library › Export**. Deleting the library folder removes the data stored there, including local backups. Keep a separate copy if you want to be able to recover it.

## When the app connects to the internet

- **Updates.** Crunch checks GitHub Releases for updates after launch, every few hours while it is open, and when you check from Settings. It downloads new versions automatically and asks before installing them. You can turn automatic downloads off in Settings; Crunch then downloads an update only when you choose to. GitHub receives your IP address and request details.
- **Images from links.** When you add an image from a web address, Crunch requests that image or the page’s preview image from the relevant website. The website receives your IP address and request details.
- **Contact.** Choosing **Contact Crunch** in the app opens the website’s contact form in your browser. Pressing **Send** on that page submits the form.

## How Crunch protects your library

The library server listens only on `127.0.0.1`, your Mac’s loopback address. Crunch checks the signature of an in-app update against its bundled public key before installing it. The updater signature is separate from Apple’s Developer ID signing. The current installer is ad-hoc signed and macOS may ask you to confirm the first launch.

Daily local backups help recover from some problems with your library. If the Mac or disk is lost, those backups can be lost with it.

## The website

- **Hosting.** Cloudflare Pages hosts the site and processes IP addresses and request details to serve it and protect it from abuse. [Cloudflare privacy policy](https://www.cloudflare.com/privacypolicy/)
- **Browser storage.** The site uses local storage to remember the last GitHub star count and session storage to remember whether the startup screen has played. The site’s code does not set cookies or run analytics or advertising scripts.
- **GitHub and Shields.io.** The website requests the star count and release information from GitHub and can use Shields.io when GitHub is rate-limited. The installer itself comes from GitHub Releases.
- **Contact.** Formspree delivers messages to us. The contact form sends your message, its topic, and your email if you provide one so we can reply. We use these submissions to respond and improve Crunch. [Formspree privacy policy](https://formspree.io/legal/privacy-policy/)
- **Donations.** The Buy Me a Coffee link opens a separate service with its own privacy policy.

## Children

Crunch isn’t directed at children under 13, and we don’t knowingly collect their information.

## Questions, deletion requests and security reports

Use the [Contact form](https://crunchdesign.pages.dev/contact) to ask a question, request deletion of a message you sent, or report a security issue privately. Include the email address you used, if any, when requesting deletion. Please leave out passwords, private board contents and other sensitive information from security reports.

If this policy changes, we’ll update this document.
