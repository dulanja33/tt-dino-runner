<!---

This file is used to generate your project datasheet. Please fill in the information below and delete any unused
sections.

You can also include images in this folder and reference them in the markdown. Each image must be less than
512 kb in size, and the combined size of all images must be less than 1 MB.
-->

## How it works

Dino Runner is a small endless-runner game, inspired by the dinosaur game in Chrome. It draws a 640x480 VGA picture
(60 Hz, 25.175 MHz pixel clock) through the TinyVGA Pmod. Jump over the cactuses: the game speeds up as your
score grows, and ends when the dino touches a cactus.

![Dino Runner screenshot](dino_runner.png)

There is no frame buffer. Every pixel's colour is worked out while the beam scans the screen, from the beam
position and a few registers that hold the game state:

| Part | How it is made |
| --- | --- |
| Dino | An 8x8 pixel sprite drawn 4 times larger (32x32), with two leg frames for running |
| Jump | The dino's height and speed are updated once per frame; gravity takes 1 from the speed each frame |
| Cactuses | Up to two on screen. Each new one gets a random height (short or tall) and a random gap from a pseudo-random generator |
| Collision | Pixel-perfect: if a dino pixel and a cactus pixel are drawn at the same spot, the game ends |
| Score | Three decimal digits, drawn as seven-segment numbers. It goes up by 1 every 8 frames |
| Speed | Starts at 4 pixels per frame, and goes up by 1 every 100 points, to a maximum of 8 |
| Ground | A line with dashes that scroll at the game speed |

## How to test

1. Connect the TinyVGA Pmod to the output pins and a VGA monitor to the Pmod.
2. Set the clock to 25.175 MHz (25.2 MHz also works) and reset the design.
3. Press the jump button (`ui[0]`) to start. The dino runs and cactuses come from the right.
4. Press jump to hop over each cactus. When you hit one, the screen turns red: press jump again to restart.
5. Turn on `ui[1]` for night mode (dark blue sky).

Instead of a button on `ui[0]`, you can use the Gamepad Pmod on the input pins: A, B or Up make the dino jump.

You can also play it in the browser at [VGA Playground](https://vga-playground.com/?repo=dulanja33/tt-dino-runner):
turn on the gamepad (the controller icon), then press `A` on the keyboard to jump.

| Pin | Function |
| --- | --- |
| `ui[0]` | Jump / start (button, active high) |
| `ui[1]` | Night mode (switch) |
| `ui[4]`, `ui[5]`, `ui[6]` | Gamepad Pmod latch, clock, data (optional) |
| `uo[7:0]` | TinyVGA Pmod: HSync, B0, G0, R0, VSync, B1, G1, R1 |

## External hardware

- TinyVGA Pmod and a VGA monitor (640x480 @ 60 Hz)
- A push button on `ui[0]`, or the Gamepad Pmod with a SNES-style controller
