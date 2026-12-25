# Look and motion

The film is `design/demo` (open `film.html`, or `node design/demo/render.mjs film`). It is built into the app (`lib/scene.dart`) and the web page (`assets/index.html`).

**Look.** Black line drawings on white, one typeface (Arimo in the film, each device's own sans serif in the app and page), hairlines between rows. The only colour is the user's own photos, and only once they have landed.

| When | What moves | What it tells you |
|---|---|---|
| Nobody connected | The other phone is dashed | There is no one there |
| New connection | The drawn phone turns to face you and becomes the screen; the code spreads from its centre | This phone is what gets scanned |
| Request | A pen writes the number on the phone; the page shows four dashed places, and the same pen writes each digit as it is typed. A wrong number shakes | Only someone who sees the phone can type it |
| Right number | The dashed phone is drawn in, on both screens together; the measuring line opens between them | You are connected |
| Files chosen | Photos lift off the grid, lose their colour and stack above the phone | These are ready to go |
| Moving | Sheets arc across, bend with the air and push the pile down as they land; the phone fills with hatching; digits roll | Direction, progress, speed |
| Landed | Colour sweeps over the sheet | This file is saved |
| Done | The newest sheets lie down as pictures in the list | Here is where you open them |
| Disconnected | The phone goes back to dashes | Nobody has access any more |

**Rules.** Buttons change in place. Words leave before their replacements arrive. Taps answer at once; only the story moves slowly. With reduced motion: no flights or turning, only fades, the hatching and the numbers.

**Other states.** Paused: the measuring line turns to dashes and the sheet hangs in the air. No Wi-Fi: waves above the dashed phone. Error: both phones dashed. Dark mode: the same lines, light on dark; the QR code stays black on white so that cameras read it. A file that is not a photo keeps its line drawing.

**Different from the film.** The app has no photo grid of its own, so sheets appear on the phone they start from.

**Logo** (`design/logo`). An empty phone and a filled phone make an H; the sheet between them turns from black to white where it crosses. The sheet crosses once when the app opens. The shape lives in `lib/logo.dart`, `res/drawable/ic_mark.xml`, `ic_notify.xml` and the web page, so change all four together.

**Structure.** One canvas that fills the screen, a glass bar floating at the top and a glass dock at the bottom. The bar holds the logo, who is connected, the network and Disconnect. The network button opens a pane that shows the way the files take, the link speed, an estimate for 1 GB and what would be faster. The dock holds the next step (one or two buttons) and three places: Home, Files, Help. Home shows the drawing and the newest files, Files shows everything plus the room left, Help plays the four steps with the same drawing as Home. A connection request always opens Home. While a job runs, Home shows its percentage from the other two.

**Glass** (`lib/glass.dart`). Used only where something passes underneath: the bar, the dock, and questions that lie over the canvas. Its tint keeps words at 4.5 to 1 over pure black or white, and it turns solid with high contrast (Android) or reduced transparency (Safari).

| When | What moves |
|---|---|
| Another place | A lens stretches across the dock to it, front edge first; the canvas slides in from that side |
| Buttons come or go | The dock grows or shrinks around them |
| Help opens | The drawing plays the steps once, 4.2 s each; a line above the step shows how far it is. A tapped step stays |
| Network pane opens | An arrow is drawn from device to device, by way of the router if there is one |

Panes share one blur, there is no colour pass and no blur over the whole screen, because those made a vivo V2030 stutter.
