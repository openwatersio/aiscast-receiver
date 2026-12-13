# Put the receiver software on a memory card

This guide shows how to copy the Open Waters receiver software onto a microSD card. The receiver is a small computer called a Raspberry Pi, and the card is where its software lives. You do this once, on your own computer, with a free program called Raspberry Pi Imager. It takes about 15 minutes.

If your kit came with a card that is already prepared, skip to [Start the receiver](#start-the-receiver).

## What you need

- A computer running Windows, macOS or Linux.
- A microSD card of 16 GB or more. Everything on the card is erased, so use a new one or one with nothing you want to keep.
- A card reader. Many laptops have a slot for a full-size SD card, and microSD cards are often sold with an adapter that fits it. Otherwise use a USB card reader.
- The receiver software file. Its name starts with `openwaters-receiver` and ends with `.img.xz`.

## 1. Download the receiver software

Open the [latest release of the receiver software](https://github.com/openwatersio/aiscast-receiver/releases/latest). Under "Assets", click the file whose name ends with `.img.xz`, and save it somewhere easy to find, such as your Downloads folder.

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

Imager lists its steps down the left side: **Device**, **OS**, **Storage**, **Customisation**, **Writing** and **Done**. You move forward with the **NEXT** button at the bottom right. Imager skips **Customisation** for the receiver software, because it is already set up.

![Raspberry Pi Imager when it first opens, on the Device step](images/flashing/02-device.png)

## 5. Choose your Raspberry Pi

On the **Device** step, choose the model of Raspberry Pi in your kit, such as **Raspberry Pi 4** or **Raspberry Pi 5**. The model name is printed on the board, for example "Raspberry Pi 4 Model B". Then choose **NEXT**.

## 6. Choose the receiver software

On the **OS** step, scroll to the bottom of the list and choose **Use custom**.

![The OS step scrolled to the bottom, showing Use custom](images/flashing/04-use-custom.png)

A window opens for you to pick a file. Find the receiver software file you downloaded in step 1, select it, and choose **Open**. Then choose **NEXT**.

![The file window with the receiver software file selected](images/flashing/05-select-file.png)

## 7. Choose the card

On the **Storage** step, choose your microSD card. It may be listed under the name of the card reader, such as "Generic MassStorageClass Media", so check the size to pick the right one: a 32 GB card shows as 32 GB. Leave **Exclude system drives** ticked, which keeps your computer's own disk off the list. Then choose **NEXT**.

If the card isn't listed, take it out, put it back in, and wait a few seconds.

![The Storage step with the microSD card selected](images/flashing/06-storage.png)

## 8. Write the card

Imager goes straight from **Storage** to the **Writing** step and shows a summary of your choices. Check that **Operating system** shows the receiver software file and **Storage** shows your card, then choose **WRITE**.

![The Writing step showing the chosen file and card](images/flashing/08-write.png)

Imager warns you that it is about to erase all data on the card and that this cannot be undone. Choose **I UNDERSTAND, ERASE AND WRITE**.

![The warning that the card will be erased](images/flashing/09-erase-warning.png)

Your computer may ask for permission before Imager can write to the card. On macOS, enter the password you use to log in to your Mac. On Windows, choose **Yes**.

Imager now copies the software to the card and then checks the copy. This takes 5 to 10 minutes. Leave the card in and keep your computer awake until it finishes.

![Imager writing to the card](images/flashing/10-writing.png)

## 9. Take the card out

When Imager reaches the **Done** step, choose **Finish** and take the card out of your computer.

![The Done step](images/flashing/11-done.png)

Your computer may say that it can't read the card, or offer to format it. That is expected, because the card is now set up for the Raspberry Pi and not for your computer. Choose **Cancel** or **Ignore**, and don't format it.

## Start the receiver

1. With the Raspberry Pi unplugged from power, push the microSD card into the slot on the underside of the board, metal contacts facing the board, until it stops.
2. Plug the radio receiver into one of the Raspberry Pi's USB ports and connect its antenna.
3. If you can, connect the Raspberry Pi to your router with a network cable. Without a cable it uses Wi-Fi, which you set up in the next section.
4. Plug in the power supply. A red light shows the board has power, and a green light flickers while it starts.

![A Raspberry Pi with the card, radio receiver, network cable and power connected](images/flashing/12-connected.png)

The first start takes a few minutes longer than later ones, while the receiver downloads the rest of its software. After that it sends what it hears to Open Waters on its own, and it starts again by itself after a power cut. You don't need a screen or keyboard.

## Connect it to Wi-Fi

Skip this section if you used a network cable.

1. Wait about two minutes after plugging in the power.
2. On a phone, open the Wi-Fi settings and join the network whose name starts with **OpenWaters-**. It has no password.
3. A setup page opens by itself. If it doesn't, open a web browser on the phone and go to `http://192.168.42.1`.
4. Under **Country**, choose the country you are in. Wi-Fi rules differ by country, and this lets the receiver use the same channels as your router.
5. Choose your Wi-Fi network from the list, type its password, and choose **Connect**.

The list updates by itself while the receiver looks for networks, so if your network isn't there yet, wait a few seconds. If the page says the list was made when the setup network started, the list doesn't update: move the receiver closer to your router, unplug its power and plug it back in, and it will look again.

The **OpenWaters-** network then disappears while the receiver joins your Wi-Fi. If it comes back after a minute, the password was wrong or the network was out of reach: join it again and try once more.

Once the receiver is on your network, any phone or computer on the same network can see how it's doing at `http://openwaters.local`. Its **Settings** page, linked from there, is where you can move it to another Wi-Fi network later. If Open Waters support asks you for a code, it's under **Remote support** near the bottom of the Settings page.

## Check that it's working

Open the [Stations page](https://openwaters.io/ais/stations) and look for a new station.

## If something goes wrong

- **Imager says the write or the check failed.** Take the card out, put it back in, and start again from step 4. If it fails twice, try another card or card reader: worn cards and cheap readers are the usual cause.
- **The card isn't listed on the Storage step.** Check the card is pushed fully into the reader. Some full-size adapters have a small lock switch on the side, which must be in the unlocked position.
- **You picked the wrong file.** Choose **BACK** until you reach the **OS** step, then choose **Use custom** again.
- **The receiver doesn't appear on the Stations page after 30 minutes.** With a network cable, check it is connected at both ends and that the lights next to the network socket on the Raspberry Pi are on. With Wi-Fi, look for the **OpenWaters-** network on your phone: if it's there, the receiver could not join your Wi-Fi, so set it up again. Then unplug the power, wait 10 seconds, and plug it in again.

<!-- TODO: say how to reach Open Waters for help. -->
