# ESCA Assistant

Chat and voice with the language model on the DX-U2100 (design board 5).
ESCA answers from the board's services through esca-llmd's tools; anything
that would act on a device is proposed as a plan and runs only once
approved, each step checked again by esca-guardd.

| View | Shows |
|---|---|
| Chat | Conversations; the answer written sentence by sentence (Llm1 `Token`), what ESCA is checking (`ToolCalled`), plans to approve (`PlanProposed`, `ApprovePlan`) |
| Voice | Listening with the microphone level (Voice1 `StartListening`, `Level`), what was heard (`Transcript`), the spoken answer (`AssistantTurn` and Llm1 `Token`) |
| What ESCA can do | Examples by subject; a tap asks it |
| Settings | The model and its speed (Llm1 `GetState`), wake word, speaking replies, which tool groups ESCA may use, chat history |

Typed questions go to Llm1 in this application's own session and, when
"Speak replies" is on, the answer is read out with Voice1 `Say`. Spoken
questions go through esca-voiced, which hands them to Llm1 itself.

Settings of this application and, when the `assistant.history` preference
is on, the conversations are kept in `$XDG_DATA_HOME/esca/assistant/`.
`--voice` on the command line opens it listening (the wake word, the Home
voice button).

The overlay over another application (E3) needs the overlay layer of
esca-overlay.so, which a Flutter window cannot bind; it is not part of this
application yet.

## Building and testing on the development host

    flutter pub get
    flutter analyze
    flutter test

`test_screenshots/` renders each view in both themes. The Raspberry Pi 4
voice application stays on the `flutter` branch.
