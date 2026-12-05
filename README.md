# <p align="center"> CaseGen </p>

<p align="center">
  <img src="./assets/logo.png" width="120" alt="CaseGen logo" />
</p>
<p align="center">
  Pick a side on a real decision. Defend it to someone who saw it differently.
</p>

### Concept

Thunderbird can put its next hire on the email client or its own hosted inbox. Where would you send them? Write the argument you would take to the team. Then meet two people who discussed the underlying story on Hacker News, read what mattered to each of them and respond to one.

CaseGen is a debate game in Spanish and English. Edited cases link to the original reporting and to each participant’s actual comment. The live feed lets you play a new discussion when two participants are available. Your notebook keeps your defense and reply on your phone. An optional AI opponent can challenge that defense using the comment you picked.

### Usage

1. **Find your subject.** Open *For you* and choose topics or follow a keyword. Your choices filter the edition and live stories. Tap a followed keyword to search Hacker News. The app checks for that whole word or phrase in the title, site name or post text. Cases related to earlier defenses move up. *Offtopic* takes you outside your selected interests.
2. **Take a stand.** Read the case and its source. Pick a position or write your own, then give your reason. Context clues are available if you need them.
3. **Answer someone.** Read the outcome and the two perspectives. Pick a participant and reply. Ask the AI for a counterargument grounded in that person’s comment and your defense. Each generated turn is labeled as a simulation and links back to the original comment. When you write back, you can request another turn or just save your answer in the notebook.
4. **Keep the argument.** Your notebook saves unfinished and completed debates. Reopen or copy a finished defense. Finishing a thread clears it from your recommendations. You can resume a saved Hacker News debate offline with the same two comments you originally read. Earlier business cases, fieldwork and proposals are accessible from the case archive.

### Requirements

Install the Android APK from [GitHub Releases](https://github.com/msiciliag/casegen/releases). To run on Android or iOS from source, use `flutter pub get` and `flutter run`. Installing on a physical iPhone requires Apple signing.

The included edition and your notebook work offline. Live threads, external sources and editorial updates use the internet. You can play and save a defense without an account or an API key. If you ask for an AI turn, the app sends the case context, selected source and your argument and conversation to your configured Groq or compatible provider. For edited cases it checks the original Hacker News comment and falls back to the editorial paraphrase when the original is unavailable. Live rounds use their saved excerpt. The same optional connection powers interviews and feedback in the archive. Keys are stored in the device’s secure storage.

### Stack

Flutter and SQLite. Live discussions use the [public Hacker News API](https://github.com/HackerNews/API). To publish another bilingual edition, see the [editorial guide](editorial/ROUNDS.md). The earlier Python/Flet desktop app shares the historical business cases and can be run with `python main.py` after installing `requirements.txt`.
