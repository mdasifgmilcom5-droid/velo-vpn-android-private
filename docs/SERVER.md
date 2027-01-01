# VeloVPN server — সৎ প্ল্যান

App তৈরি, real WireGuard tunnel আছে। কিন্তু **server ছাড়া VPN চলবে না** —
কোনো app-ই পারে না। User যেন শুধু Connect চাপে, তার জন্য:

1. একটা দেশে server নাও (Oracle Cloud free = শুধু ১টা home region,
   signup-এর সময় বাছা দেশ পরে বদলানো যায় না; Singapore বা UK একটা বেছে নাও)।
2. Server-এ WireGuard বসাও।
3. একটা ছোট provisioning service চালাও যেটা প্রতিটা ফোনের জন্য
   **আলাদা key/config** বানিয়ে দেয়:
   `GET https://your-server/config?country=SG` → WireGuard .conf text
   (একই config সবাইকে দিলে একজন আরেকজনকে কেটে দেবে।)
4. App-এর Profile → Server setup-এ ওই URL বসাও।
   তারপর user দেশ বেছে Connect চাপলেই চলবে, file import লাগবে না।
5. বাকি দেশ পরে আলাদা server দিয়ে একইভাবে যোগ হবে।

ততদিন test: Profile → দেশ বেছে .conf import (যেমন Proton free config),
তারপর Home-এ power button চাপলেই real connect হবে।
নিজের private .conf কখনো chat/GitHub-এ দিও না।
