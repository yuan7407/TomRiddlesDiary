# Tom Riddle's Diary Privacy Policy

Effective date: 2026-12-15

This policy applies to Tom Riddle's Diary on the App Store ("the App"). It explains what the App collects, who it is sent to, where it is stored and how to delete it. Every statement below was checked against the App's source code.

## 1. No account

The App has no accounts. You do not sign up or log in, and the App does not collect your email address, phone number or any account details.

## 2. What is stored on your phone

- **His memory**: the name you asked him to call you, what he remembers (a short summary of earlier conversations), the last few exchanges word for word (what you wrote and what he wrote back), and the record of your consent to sharing (when you agreed). This is encrypted with AES-GCM and stored in the App's own folder (Application Support) with the system's file protection turned on. The encryption key is kept in this device's keychain, usable only on this device after its first unlock, and is not synced through iCloud.
- **Handwriting on the page**: not saved to storage. When you close the App, what you wrote on the paper is gone.
- **System settings**: the App reads only your system "Region" setting to choose which local numbers to show on the help slip. This setting is not sent anywhere.

## 3. What is sent

The App sends nothing until you agree by drawing a check mark on the page. Until then, what you write stays on the paper and no request is made.

After you agree, each time you finish writing, the App sends the following to **DeepSeek** (a Chinese company providing AI models) so that your writing can be read and answered:

- what you wrote (the text your phone recognized on the device);
- an image of this round's handwriting (a black-on-white PNG containing only what you wrote this round);
- a summary of how you wrote (number of strokes, speed, pauses and shapes, as a few numbers, without coordinates);
- your name, what he remembers, and the last few exchanges;
- the line he wrote first when you opened the diary this time.

When enough exchanges have built up, the App sends the oldest few to DeepSeek to be condensed into a short summary of "what he remembers", which is then stored back in the encrypted file on your phone.

Network requests use HTTPS and leave no network cache on the device.

The current release version is not yet connected to the reply service: it contains no access key, nothing listed above is sent, and the page says plainly that he cannot answer right now. The plan is for the release version to send to DeepSeek through a relay server we operate. That server is not live yet. How it handles content will be described here, based on the actual implementation, once it is live; until then this policy makes no promises about it. (To be verified: this paragraph will be rewritten when the secure backend is live.)

## 4. How DeepSeek handles this data

How DeepSeek processes, retains and uses the data it receives **is governed by DeepSeek's official terms**. We cannot make any promises on DeepSeek's behalf.

DeepSeek privacy policy: (link to be verified)

## 5. No tracking

The App does not track you, does not show ads, does not include any analytics or third-party SDKs, and does not link your data with data from other apps or websites.

## 6. Notifications

After you agree, the App asks once for notification permission using the system prompt. If you decline, the App will not ask again.

If you allow it and you have not written for a day, the App reminds you once on your phone. The reminder is scheduled locally on the phone, does not go through any server, and is a fixed sentence ("It's been a day since you last wrote. The page is still waiting for your next line.") that contains nothing you wrote. Each time you write, the reminder moves back by a day (this includes writing after you withdraw consent). Withdrawing consent does not cancel a reminder that is already scheduled: it only goes off on your phone and sends nothing. You can turn off the App's notifications at any time in the system Settings.

## 7. Withdrawing consent and deleting data

- **Withdraw consent**: you can withdraw consent in the Pensieve. After that, the App sends nothing, including no conversations for condensing his memory. If he is in the middle of replying when you withdraw, the request already sent cannot be called back, and his reply is still written on the page when it arrives; the App does not send that request again. To agree again, draw another check mark on the page. (To be verified: the location and wording of the Pensieve entry will be checked after merging.)
- **Delete all diary entries**: at the bottom of the Pensieve you can delete all diary entries. This clears his memory and your consent record, and the App asks again the next time you open it. (To be verified: the location and wording of this entry will be checked after merging.)
- **Delete the App**: deleting the App deletes the encrypted memory file. The key in the keychain may remain in the system, but without the file it cannot decrypt anything.
- Content already sent to DeepSeek cannot be deleted from within the App; see section 4.

## 8. Children

The App is not directed at children under 13.

## 9. Changes and contact

If this policy changes, this page will be updated along with its effective date.

Contact: [yuan7407@gmail.com](mailto:yuan7407@gmail.com), or see the [support page](https://tomriddlesdiary.yuan7407.workers.dev/support?lang=en).
