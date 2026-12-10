# Put the receiver software on a memory card

This guide shows how to copy the Open Waters receiver software onto a microSD card. The receiver is a small computer called a Raspberry Pi, and the card is where its software lives. You do this once, on your own computer, with a free program called Raspberry Pi Imager. It takes about 15 minutes.

If your kit came with a card that is already prepared, skip to [Start the receiver](#start-the-receiver).

## What you need

- A computer running Windows, macOS or Linux.
- A microSD card of 16 GB or more. Everything on the card is erased, so use a new one or one with nothing you want to keep.
- A card reader. Many laptops have a slot for a full-size SD card, and microSD cards are often sold with an adapter that fits it. Otherwise use a USB card reader.
- The receiver software file. Its name starts with `openwaters-receiver` and ends with `.img.xz`.

## 1. Download the receiver software

Download the receiver software file from the link Open Waters sent you and save it somewhere easy to find, such as your Downloads folder.

<!-- TODO: add the download link once the image has a home. -->

The file is about 350 MB. Leave it as it is: you don't need to open it or unzip it.

## 2. Install Raspberry Pi Imager

Raspberry Pi Imager is the program that copies the software onto the card. It is made by Raspberry Pi and is free. Download the version for your computer:

- **Windows:** [Download Raspberry Pi Imager for Windows](https://downloads.raspberrypi.com/imager/imager_latest.exe). Open the downloaded file and follow the installer. If Windows asks whether to let the program make changes to your device, choose **Yes**.
- **macOS:** [Download Raspberry Pi Imager for macOS](https://downloads.raspberrypi.com/imager/imager_latest.dmg). Open the downloaded file, then drag the Raspberry Pi Imager icon onto the Applications folder.
- **Linux:** [Download Raspberry Pi Imager for Linux](https://downloads.raspberrypi.com/imager/imager_latest_amd64.AppImage). This is an AppImage for 64-bit Intel and AMD computers. Open the file's properties, allow it to run as a program, then open it.

All three downloads are also on the [Raspberry Pi software page](https://www.raspberrypi.com/software/).

![The Raspberry Pi Imager installer](images/flashing/01-install.png)

## 3. Put the card in your computer

Put the microSD card into the card reader and the card reader into your computer. If your computer offers to format the card or open it, close that message.

## 4. Open Raspberry Pi Imager

Open Raspberry Pi Imager from the Start menu on Windows, the Applications folder on macOS, or the file you downloaded on Linux.

Imager walks you through a few screens in order: **Device**, **OS**, **Storage** and **Writing**. Each one has a **Next** button.

![Raspberry Pi Imager when it first opens](images/flashing/02-open.png)

## 5. Choose your Raspberry Pi

On the **Device** screen, choose the model of Raspberry Pi in your kit. The model name is printed on the board, for example "Raspberry Pi 4 Model B". Then choose **Next**.

![The Device screen with a Raspberry Pi model selected](images/flashing/03-device.png)

## 6. Choose the receiver software

On the **OS** screen, scroll to the bottom of the list and choose **Use custom**.

![The OS screen scrolled to the bottom, showing Use custom](images/flashing/04-use-custom.png)

A window opens for you to pick a file. Find the receiver software file you downloaded in step 1, select it, and choose **Open**. Then choose **Next**.

![The file window with the receiver software file selected](images/flashing/05-select-file.png)

## 7. Choose the card

On the **Storage** screen, choose your microSD card. Check the name and size so you pick the right one: a 32 GB card shows as about 32 GB. Leave **Exclude system drives** turned on, which keeps your computer's own disk off the list. Then choose **Next**.

If the card isn't listed, take it out, put it back in, and wait a few seconds.

![The Storage screen with the microSD card selected](images/flashing/06-storage.png)

## 8. Skip customisation

If Imager shows a **Customisation** screen, choose **Skip customisation**. The receiver software is already set up, and settings entered here are not used.

If Imager goes straight to the **Writing** screen, carry on to the next step.

![The Customisation screen, if it appears](images/flashing/07-customisation.png)

## 9. Write the card

On the **Writing** screen, check that the software file and the card are the ones you chose, then choose **Write**.

![The Writing screen showing the chosen file and card](images/flashing/08-write.png)

Imager warns you that everything on the card will be erased. Choose **I understand, erase and write**.

![The warning that the card will be erased](images/flashing/09-erase-warning.png)

Your computer may ask for permission before Imager can write to the card. On macOS, enter the password you use to log in to your Mac. On Windows, choose **Yes**.

Imager now copies the software to the card and then checks the copy. This takes 5 to 10 minutes. Leave the card in and keep your computer awake until it finishes.

![Imager writing to the card](images/flashing/10-writing.png)

## 10. Take the card out

When Imager shows the **Done** screen, choose **Finish** and take the card out of your computer.

![The Done screen](images/flashing/11-done.png)

Your computer may say that it can't read the card, or offer to format it. That is expected, because the card is now set up for the Raspberry Pi and not for your computer. Choose **Cancel** or **Ignore**, and don't format it.

## Start the receiver

1. With the Raspberry Pi unplugged from power, push the microSD card into the slot on the underside of the board, metal contacts facing the board, until it stops.
2. Plug the radio receiver into one of the Raspberry Pi's USB ports and connect its antenna.
3. Connect the Raspberry Pi to your router with a network cable.
4. Plug in the power supply. A red light shows the board has power, and a green light flickers while it starts.

![A Raspberry Pi with the card, radio receiver, network cable and power connected](images/flashing/12-connected.png)

The first start takes a few minutes longer than later ones, while the receiver downloads the rest of its software. After that it sends what it hears to Open Waters on its own, and it starts again by itself after a power cut. You don't need a screen or keyboard.

To check that it's working, open the [Stations page](https://openwaters.io/ais/stations) and look for a new station.

## If something goes wrong

- **Imager says the write or the check failed.** Take the card out, put it back in, and start again from step 4. If it fails twice, try another card or card reader: worn cards and cheap readers are the usual cause.
- **The card isn't listed on the Storage screen.** Check the card is pushed fully into the reader. Some full-size adapters have a small lock switch on the side, which must be in the unlocked position.
- **You picked the wrong file.** Go back to the **OS** screen and choose **Use custom** again.
- **The receiver doesn't appear on the Stations page after 30 minutes.** Check the network cable is connected at both ends and that the lights next to the network socket on the Raspberry Pi are on. Unplug the power, wait 10 seconds, and plug it in again.

<!-- TODO: say how to reach Open Waters for help. -->
