# The installer opens by itself on the stick's first screen, once. Leaving it gives a normal command line.
if [ "$(tty)" = /dev/tty1 ] && [ ! -e /run/oblio-installer-started ]; then
    touch /run/oblio-installer-started
    oblio-install
fi
