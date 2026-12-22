#!/bin/bash
# Oracle Cloud VM Setup Script for Twitter Curation Bot
# Run this ONCE after SSH-ing into your new VM

set -e

echo "=== Installing Python and pip ==="
sudo apt update && sudo apt install -y python3 python3-pip python3-venv

echo "=== Creating bot directory ==="
mkdir -p ~/twitter-bot
cd ~/twitter-bot

echo "=== Creating virtual environment ==="
python3 -m venv venv
source venv/bin/activate

echo "=== Installing dependencies ==="
pip install python-telegram-bot==21.11.1 apify-client httpx

echo "=== Writing environment config ==="
: "${TELEGRAM_BOT_TOKEN:?Set TELEGRAM_BOT_TOKEN before running this script}"
: "${TELEGRAM_CHANNEL_ID:?Set TELEGRAM_CHANNEL_ID before running this script}"
: "${APIFY_API_TOKEN:?Set APIFY_API_TOKEN before running this script}"
cat > .env << ENVEOF
TELEGRAM_BOT_TOKEN=${TELEGRAM_BOT_TOKEN}
TELEGRAM_CHANNEL_ID=${TELEGRAM_CHANNEL_ID}
TWITTER_LIST_URL=${TWITTER_LIST_URL:-https://x.com/i/lists/2078086710118715619}
APIFY_API_TOKEN=${APIFY_API_TOKEN}
TWITTER_AUTH_TOKEN=${TWITTER_AUTH_TOKEN:-}
TWITTER_CT0=${TWITTER_CT0:-}
ENVEOF
chmod 600 .env

echo "=== Creating systemd service ==="
sudo tee /etc/systemd/system/twitter-bot.service > /dev/null << 'EOF'
[Unit]
Description=Twitter Curation Telegram Bot
After=network.target

[Service]
Type=simple
User=$USER
WorkingDirectory=/home/$USER/twitter-bot
EnvironmentFile=/home/$USER/twitter-bot/.env
ExecStart=/home/$USER/twitter-bot/venv/bin/python bot.py
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

# Fix the $USER in the service file
sudo sed -i "s|\$USER|$USER|g" /etc/systemd/system/twitter-bot.service

echo ""
echo "=== SETUP COMPLETE ==="
echo ""
echo "Now upload bot.py to ~/twitter-bot/ and run:"
echo "  sudo systemctl daemon-reload"
echo "  sudo systemctl enable twitter-bot"
echo "  sudo systemctl start twitter-bot"
echo ""
echo "To check logs:  sudo journalctl -u twitter-bot -f"
echo "To restart:     sudo systemctl restart twitter-bot"
