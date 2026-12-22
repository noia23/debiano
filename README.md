# Sobre
Scripts para configurar o debian no meu gosto

E estou tentando aprender como funciona as coisas no Linux,
e deixando um linux mais leve possivel para ser usado com comutadores antigos
por isso a opção de usar o Debian, e ir configurando somente com as coisas basicas para uso no dia a dia.



comando para executar:

e o Debian 13 vier com sudo instalado:
wget -qO- "https://raw.githubusercontent.com/noia23/debiano/refs/heads/main/instalador.sh" | sudo sh


e o Debian 13 vier sem sudo instalado (só root):
su -c 'wget -qO- "https://raw.githubusercontent.com/noia23/debiano/refs/heads/main/instalador.sh" | sh'


Atualizar um Sistema já instalado:

wget -O- "https://raw.githubusercontent.com/noia23/debiano/refs/heads/main/instalador.sh" | sudo sh -s -- --update
