# The App Store listing (draft)

The name, the subtitle and the main category are Jamie's (2026-12-30) and in App
Store Connect. Every other word is a draft for Jamie to edit, and entering it,
uploading a build and submitting are each Jamie's call
([From TestFlight to the App Store](DISTRIBUTION.md)). Field limits are Apple's.

## The listing

**Name** (30): `Changelog: Your Daily Journal`

**Subtitle** (30): `Notes, places and countdowns`

The old name, Changelog for Release Notes, read as a developer's tool to anyone
who didn't know Release Notes. The name under the icon stays Changelog.

**Promotional text** (170, changes without a review):

> What changed today? Write a line and tap Commit. Changelog keeps it in your
> journal, with your photos, your voice and where you were.

**Description** (4,000):

```text
Changelog is a daily journal for what changed today. Write a line, add a photo, your voice or where you are, and it's kept.

Every day has a number, and it's yours. Born on March 2, 1985, you're version 4.1.302 today: four decades, one year and 302 days. Tomorrow you're 4.1.303, and your journal is the record of what changed in each one.

THE FAST WAY IN
• Log opens on today's version, ready for a line.
• Add photos, a voice memo, or where you are.
• Write from the share sheet, Siri, a widget, Control Center or the Action Button.
• Start from one of your iPhone's journaling suggestions: a workout, a song, a place.
• Offline is fine. A note waits on your phone until it's sent, and is never sent twice.

YOUR NOTES ALONG
• Read any day, whole, with its photos and recordings.
• See this day in years past.
• Search every word, or open a tag.
• See your notes on a map.
• Lock reading behind Face ID. Adding a note never waits for it.

WHAT'S AHEAD
• Birthdays, anniversaries, trips and events, each with its countdown.
• Reminders when you want them.

CHECK-INS, IF YOU WANT THEM
Turn them on, and the places you stop are added to your Activity, to name and write about. They're off until you turn them on, and you can delete one or all of them.

YOURS
No ads and no tracking. Export everything, or delete your account, any time.

WITH RELEASE NOTES
Your journal is kept in Release Notes, the service behind Changelog. Read and write it on the web too, and get an email each morning with your new number and some of what you've written before.

WHAT YOU NEED
A Release Notes account, which is free and comes with a subscription to the Weekly Thing, Jamie Thingelstad's free email newsletter. You can sign up for both from the app.
```

**Keywords** (100 bytes; the name's and subtitle's words count already):
`diary,log,voice memo,photo,birthday,reminder,memory,check-in,widget,timeline,private,map,trip`

| Field | Answer |
| --- | --- |
| Primary category | Lifestyle |
| Secondary category | Productivity |
| Price | Free, with nothing to buy |
| Support URL | `https://notes.yourversionnumber.com/guide/changelog/` |
| Marketing URL | `https://notes.yourversionnumber.com/` |
| Privacy policy | `https://notes.yourversionnumber.com/privacy/` |
| Copyright | `2026 Jamie Thingelstad` |
| Version | Changelog's number on the day of the build, not 1.0 |

A first version has no What's New. The support page says "In testing on
TestFlight" until release day, when its link changes.

## Age rating

Answer none or no to everything. It should come out as 4+, the lowest. The ones
worth a thought:

| Question | Answer | Why |
| --- | --- | --- |
| Unrestricted web access | No | The app has no browser. Its one web sheet is Release Notes' sign-in. |
| User-generated content | No | Notes are private to the person who writes them. Nothing is shown to anyone else in the app. |
| Social media, messaging and chat | No | There are no other people in it. |
| Shared location | No | A place goes to the person's own account, never to another person. |
| Advertising | No | There is none. |
| Medical or treatment information; health or wellness topics | None | A note can say anything, but the app offers no health content. |
| Parental controls, age assurance | No | There are none. |

## App Privacy

Apple counts what a web page shown in the app collects too, so this covers
signing up in the sign-in sheet as well as the app. Nothing is used for
tracking. Everything is for App Functionality, and linked to the person,
except the page counts.

| Data type | What it is |
| --- | --- |
| Email Address | the account |
| User ID | the account's id |
| Precise Location | a note's spot, when asked for, and check-ins: a history of the places someone stopped |
| Coarse Location | the city given at sign-up, for the time zone and the weather |
| Photos or Videos | photos on a note |
| Audio Data | voice memos |
| Other User Content | notes, tags, PDFs and Upcoming dates, with any words a journaling suggestion adds to a note |
| Other Data Types | the birthday given at sign-up, which numbers the days |
| Product Interaction | page counts on the sign-in pages, by Tinylytics: **not linked**, for Analytics |

Two are judgment calls:

- **Health and Fitness are left off** (Jamie, 2026-12-31: "It suggests a level
  of data access that is completely not the case. We never request a
  connection to the health app"). The app never asks for the Health app's data.
  A suggestion the person picks, such as a workout, becomes words in the
  draft and goes only on Commit, so it is Other User Content.
- **Page counts.** Only a page's path is sent, with no cookie and nothing that
  names anyone. It still leaves the phone and is kept.

The app's `PrivacyInfo.xcprivacy` declares what the app itself sends. The city,
the birthday and the page counts belong to the web page, so they are only here.

## Review notes

The contact and the sign-in are App Store Connect's, never this repo's. The
demo account carries the review token as its password
([the steps](DISTRIBUTION.md#2-a-few-outside-testers)).

```text
SIGNING IN
Changelog is the iPhone app for Release Notes (https://notes.yourversionnumber.com). "Sign in with Release Notes" emails a code, which you can't receive, so please use the token in the demo account's password field:
1. On the first screen, under "Or use a token", paste the token.
2. Tap "Sign in with this token".
The account is made up for review and has notes to read.

WHO CAN HAVE AN ACCOUNT
Release Notes is free. It is for readers of the Weekly Thing, a free email newsletter by the same person, so signing up checks that the address is subscribed and offers to subscribe it. That can be done from the app: "Sign in with Release Notes", then a new address. Nothing is sold in the app, and nothing in it is locked behind a payment.

DELETING AN ACCOUNT
Settings, "Delete your account" opens the page that deletes the account and everything in it.

LOCATION, INCLUDING ALWAYS
Changelog asks for Always only if the person turns on "Notice where I stop" under Check-ins in Settings. It is off by default. Nothing else needs it: a note's place and "Check in now" ask for While Using, one fix at a time.
It uses the Visits service (startMonitoringVisits), not continuous tracking. iOS reports an arrival or a departure, often with the app closed, which is why it must be Always. Each stop goes to the person's own Activity, where they can name it, write about it, and delete it or all of them.
A short review won't see a visit. "Check in now" on Log or Activity shows what a stop looks like.

JOURNALING SUGGESTIONS
The Moments button opens Apple's picker. What the person picks fills the draft, and nothing is sent until they tap Commit.

VERSION NUMBER
The app numbers itself by days since its start on October 29, 2026, as Release Notes numbers a person's life, so a first version of 0.0.x is meant. It is finished, not a beta.
```

## Screenshots

`scripts/store-screenshots.sh "iPhone 18 Pro"` (1206 × 2622) and
`"iPhone 18 Pro Max"` (1320 × 2868) make them into `build/store/`, which git
ignores, from a fictional account on the Release Notes dev server. In order,
with a caption for each if they are framed:

1. Log: "What changed today?"
2. Notes: "Every day, with its number"
3. A note: "Your photos, your words"
4. Upcoming: "What ships next"
5. The map: "Where it happened"

Apple wants iPhone Duo screenshots from April 2027 for apps built with the
iOS 27.1 SDK or later.

## Jamie's to answer

- The words above, and the two judgment calls under App Privacy.
- In App Store Connect: whether you are a trader under the EU's Digital
  Services Act, and which countries.
