# DataLab

A Mac app for working out the order of an album. [Download the newest version](https://github.com/billbeats/datalab/releases/latest), open the .dmg and drag DataLab to Applications. It needs an Apple silicon Mac with macOS 26 or later.

Drop in MP3 or WAV songs, drag them into order, and hear the run play back to back with an output meter and LUFS readings. The list is never saved: quitting clears it.

The pencil on a song (or Cmd+I) renames its file on disk and, for MP3s and WAVs, edits the info and cover inside the file. The audio data is not re-encoded, and tags DataLab doesn't show are kept. WAVs get both a LIST INFO and an `id3 ` chunk.

**Album Info** (Shift+Cmd+I) writes shared info (artist, album, year, cover and so on) into every song at once. Only boxes you change are written; title, track, composer, BPM, key, ISRC and lyrics stay per song.

**Album cover, album, artist, genre and year** at the top show what the songs' info says, and stay blank when it has none. Typing there and pressing Return (or clicking away) saves it into every song. Escape cancels, and an emptied box goes back to what it was; removing a name or cover is done in Album Info. Clicking the cover shows it large above the play controls (Escape, Close or a click puts it away). Right-click it for Change Album Cover, or drop a picture on it; either saves the picture into every song.

**Themes** are StemLab's: Shift-click the logo in the bottom left to step through NOIR GRIME, GOLDBRICK HEAVYWEIGHTS, SUPER BEAT BOY, NIGHT DRIVE, TAPE ROOM, TERMINAL, CRATE DIGGER, DAYLIGHT, HIGH CONTRAST and back. The choice is kept after quitting; it and the wave size are the only things the app remembers. The loudness colors mean the same in every theme, and are darker on the two light ones. The art is in `Themes`. The Night Drive poster is not included; a `night-drive.jpg` in `~/Library/Application Support/DataLab` is shown if there is one.

**Track numbers** follow the song order. They are written by a save from the pencil window or Album Info, and into exports. After that, moving songs corrects the numbers in the files that have one, two seconds after the last move. Adding or removing songs never writes by itself, so clearing out the list can't renumber an album. A song alone in the list keeps its number.

**The legend** opens with a click on the logo in the bottom left, as in StemLab, and from the Help menu. It explains every button, number and color (`Legend.swift`), so keep it in step when a control changes. The play controls keep working while it is open. Esc, Close, or a click beside it or on the logo closes it.

**Heat waves** color each moment by its loudness over about 3.5 seconds against the album's: blue is quieter, green level, then yellow, orange and red. **Narrow, Regular and Fat** size every wave, as in StemLab, and the choice is kept after quitting. **Album average** at the top is the loudness of all the songs played as one (checked against ffmpeg on a joined album). Trims count in both. **Remove from Album Average**, in a song's right-click menu and the Songs menu, or the Skit box in Compare, marks it [skit] in red and leaves it out of the album average and out of the middle that the others are compared with. It still plays and exports.

**The playhead** moves with a click or drag in the bottom waves, in the wave of any song in the list, or in the song detail. Songs are dragged into order by the rest of their row. **The picked song follows the playhead**: clicking or dragging in a wave, or one song running into the next, picks that song and scrolls the list to it. An open Trim, or several picked songs, stay put when the next song starts by itself.

**Song detail** (Cmd+D, or click or drag the divider beside the list) shows the picked song: gain to match the middle of the list, loudness, peak, bass and sub, a large heat wave, the tonal map and the stereo width. The tonal map draws the song over the range the list sits in: the middle 60% of the songs and at least 3 dB either side of the middle one. Above it is too hot, below it too quiet. Width is the sides against the center in each tone range.

**Trim** in the song detail has handles that leave an intro or outro out of every reading, Compare and the album average included. The file, playback and exports stay whole. Trims last until the song is removed or the app quits.

**Compare** (Cmd+K, above the bottom wave) swaps the song list for a table of how the songs measure up: loudness, true peak, punch, loudness range, stereo width and six tone ranges, with notes on what stands out. The measurements, limits and advice come from MasterLab; songs are compared with the middle of the list. Playback keeps going.

**Tempo and key** are worked out from the sound when songs are dropped in and fill in the BPM and Key boxes. They go into the file when it is saved from the pencil window or Album Info, and into exports. A value already in the file, such as one Serato wrote, always wins, and a box emptied by hand stays empty. The key comes from [libkeyfinder](https://github.com/mixxxdj/libkeyfinder), the detector in the Mixxx DJ app, and the tempo from StemLab's method. Serato's own method is private, so both were checked against songs Serato had analyzed: the key matched in 11 of 16 (StemLab's method matched 5) and the tempo in 22 of 26. Against 40 finished mixes with a session tempo and key: tempo 35, key 18.


Titles come from the file names, without the place number. They are written when info is saved and on every export, not when a song is dropped in. A title typed by hand is kept until the app quits.

**Side A / B** splits the wave view into the two sides of a record or tape, as even as possible unless a last song for side A is picked.

**Number Files** renames the files to match the order (`1. Tomorrow`), after a preview, replacing an old track number if there is one. Undo Numbering puts the names back. **Export**, at the bottom right, converts the whole list into a new `CD WAV` (16-bit, 44.1 kHz), `MP3 320` or `WAV 24-bit` folder in the place you pick. Originals are untouched, MP3s are copied as is for the MP3 export, info and cover carry over, and the artwork is also saved as its own file at full size. A check box there joins all the songs into one file, such as for YouTube, or with Side A / B on makes one file for each side, for a vinyl or cassette master: whole songs back to back with no change in level, at the highest sample rate among them, plus `Track List.txt` with every start time (for one file, in the form YouTube reads as chapters).

**YouTube Video**, in the same window, makes one 1080p MP4 of the whole list (H.264, AAC 320 kbps, 30 frames a second): wide, square or tall. The cover slides aside to show each song's title, artist, genre and year, its place in the list and a wave that follows the sound. The genre and year come from the file's own info and are left out when it has none. The blurred cover behind breathes with the bass, bass hits rattle the cover a little, and at each song change the cover kicks the old title and wave off screen. Text and glow colors come from the cover. Every song is a chapter in the file, and the folder also gets `Thumbnail.jpg` (3840 × 2160, with the progress bar at 30%) and `Track List.txt`, since YouTube takes its chapters from the description.

**Social Teaser**, in the same window, makes a tall (1080 × 1920) or square (1080 × 1080) MP4, or one of each, of a song's most exciting part, for one song or one for every song (skits left out). The files go straight into the place you pick, named like `2. Tomorrow - Teaser Tall.mp4`, with a number added if that name is taken. Three looks: Cover (song, cover, artist, message and site from top to bottom), Poster (the cover edge to edge) and Record (a large spinning record with an S-shaped tone arm on the right and the words over it). About 15, 30 or 60 seconds, cut to whole bars so it starts on a beat. The message (such as Out Now or Coming Soon) and the site are typed in and kept until the app quits. The site stays on screen for the whole video. The part is found from how loud and full it is, how much it lifts over what came before, how often it comes back and how busy it is. Play it there with a moving preview, try the next best part, or drag it along the wave. On tall ones, words stay out of the areas where social apps usually put their buttons and captions. The song's level is not changed.

**Upload to YouTube as Private** sends the finished video to your channel with the title, a description holding the track list, and the thumbnail. It picks up where it stopped if the connection drops. The video is made in a temporary folder and removed once YouTube has it, and if the upload doesn't finish you can try again or save it. Tick **Keep a copy on this Mac** to also save it in a folder you pick. DataLab has no Google key of its own, so each person makes a free one, once: [make a project](https://console.cloud.google.com/projectcreate), set up its [Google Auth Platform](https://console.cloud.google.com/auth/overview) as External, add your own email under Test users in [Audience](https://console.cloud.google.com/auth/audience) and leave it in Testing, make a Desktop app [client](https://console.cloud.google.com/auth/clients) and Download JSON, give that file to DataLab, turn on YouTube Data API v3, and sign in. Google's Personal mode doesn't work for channels on a brand account. Google ends a test sign-in after 7 days, so DataLab checks it when the box is ticked and asks again when needed. The key and sign-in are kept in the Mac's keychain and go only to Google. DataLab asks only for permission to upload.

- Build: `tools/build_app.sh` makes `build/DataLab.app` (Apple silicon, macOS 26 or later, because the MP3 encoder in `Vendor/lame` was built for that).
- Test: `swift test`. To print readings for real files: `DATALAB_FILES=/folder swift test --filter FileCheck`.
- `DATALAB_MUTE=1` in the environment runs the app silently, with meters still working.

Songs are joined into one continuous stream at the sample rate of the song playback started from, so songs at the same rate join sample for sample. Mono files are measured as heard on both speakers, 3 LU above tools that count one channel.

MP3 encoding uses LAME (LGPL) and mpg123, copied from Homebrew into `Vendor/lame` and linked into the app, so Homebrew isn't needed to run it.

**The ? button** (Cmd+?) turns the mouse into a question mark. Whatever is under it explains itself, and readings also show the range to aim for and what to do when they are off. The ranges come from the same limits as Compare, set around the middle of the list. Clicks are paused apart from the play controls. Esc or another click on ? leaves the mode.

The boxes beside the output meter show the loudness now, and the loudness, peak, stereo width and bass (against the middle of the list) of the whole song that is playing.

**Light on power**: with nothing playing the app does no work at all, and two seconds after a pause it lets go of the sound output and the song file. The level bars (`LevelBars.swift`) are layers moved directly by the model, outside the SwiftUI layout. Loudness numbers change 6 times a second and clocks 5. While the window is hidden or covered it only feeds the music. Set `DATALAB_SHOWN=1` to measure a covered window as if it were in view.

**Fast exports**: songs, or the two sides, are exported side by side on up to half the Mac's cores (`sideBySide` in `Export.swift`). A video draws its next frames while the last ones are being written, and its soft background is drawn at half size.

**Updates**: DataLab looks at this repository's newest release at launch, and from Check for Updates in the DataLab menu. When there is a newer version it shows a bar with an Update button, and downloads nothing before that is pressed. `latest.json` has to be signed with DataLab's key and the app inside with the developer's Apple ID, or the update is refused. Version 1.2 can't update itself to 1.3, because DataLab's ID changed in between: download 1.3 by hand once, and later updates work by themselves.

To make a release, set the version in `tools/Info.plist` and run `tools/make_release.sh "What's new"`. It signs the app, has Apple notarize it and leaves the files in `build/release`. Then upload the .dmg, .zip, `latest.json` and `latest.json.sig` to a GitHub release tagged with the version, such as `v1.2`. The source of that version has to be pushed with the same tag.

## License

DataLab's source is under the [GNU General Public License, version 3](LICENSE), because it includes [libkeyfinder](https://github.com/mixxxdj/libkeyfinder) (GPL 3). LAME and mpg123 are LGPL (`Vendor/lame`), and the VT323 font is under the Open Font License (`Themes`). The logos and names of DataLab, NOIR GRIME, GOLDBRICK HEAVYWEIGHTS and SUPER BEAT BOY belong to their owners and are not covered by the GPL.
