/* yylineno mantém a linha atual; yywrap não será chamado ao fim da entrada. */
%option noyywrap yylineno

%{
/*−−−−−−−−−−−−−−−−−−−−−−−−−− Definições −−−−−−−−−−−−−−−−−−−−−−−−−−*/
#include<stdio.h>
#include<string.h>

/* O Bison gera este cabeçalho com os códigos dos tokens e os tipos de yylval.
 * O retorno de yylex informa qual token foi reconhecido. Quando a regra
 * precisa de dados adicionais, o Flex preenche yylval antes de devolvê-lo. */
#include "parser.tab.h"

/* Limites usados pela tabela de símbolos. */
#define MAX_IDS 100000
#define MAX_TAMANHO_ID 100

void coluna_comentario_multilinha(void);
int token(int codigo);
int operador(int codigo, const char *texto);
int inserir_tabela(char *lexema);

typedef struct{
    char lexema[MAX_TAMANHO_ID + 1]; 
} Simbolo;

/* A tabela armazena cada grafia de identificador uma vez. O índice é enviado
 * no token ID e posicao indica a próxima entrada livre. O parser controla as
 * declarações, os tipos e os escopos associados a esses índices. */
Simbolo tabela_simbolo[MAX_IDS];
int posicao = 0;

/* Coluna do próximo lexema a ser reconhecido. */
int column_number = 1;

/* Integração: posição do último token devolvido ao analisador sintático. */
int linha_token = 1;
int coluna_token = 1;
/* O parser consulta este indicador ao decidir se pode exibir o IR. */
int houve_erro_lexico = 0;
%}

/* Classes básicas de lexemas. {nome} reutiliza um padrão definido nesta seção.
 * Um identificador começa com letra e pode continuar com letras ou dígitos.
 * O ponto separa os literais decimais dos inteiros. */
tipo "int"|"float"
relop_igualdade "=="|"<>"
relop_ordem "<="|">="|"<"|">"
digit [0-9]
letter [A-Za-z]
delim [ \t]
numero_inteiro {digit}+
numero_decimal {digit}+\.{digit}+
id {letter}({letter}|{digit})*

/* Comentários válidos são ignorados; o terceiro padrão detecta falta de fechamento. */
comentario_uma_linha "//"([^\n])*
comentario_multiplas_linhas "/*"([^*]|(\*)+([^*/]))*(\*)+\/
comentario_multiplas_linhas_sem_fechamento "/*"([^*]|(\*)+([^*/]))*(\*)*
ws {delim}+
other .



%%
%{
/*−−−−−−−−−−−−−−−−−−−−−−−−−−−−− Regras −−−−−−−−−−−−−−−−−−−−−−−−−−−−−*/
%}

    /* O Flex escolhe o padrão que reconhece mais caracteres. Em caso de
     * empate, escolhe a regra que aparece primeiro. Por isso, as palavras
     * reservadas e os tipos aparecem antes da regra de identificadores. */

    /* Comentários não produzem tokens. A regra de comentário de uma linha
     * deixa a quebra para a regra de nova linha, que reinicia a coluna. */
{comentario_multiplas_linhas}   { coluna_comentario_multilinha();}
{comentario_multiplas_linhas_sem_fechamento}   {
                                                    /* O Flex já contou as quebras de linha.
                                                     * Desconta cada uma para localizar a abertura. */
                                                    int linha_inicio = yylineno;

                                                    for (int i = 0; i < yyleng; i = i + 1) {
                                                        if (yytext[i] == '\n') {
                                                            linha_inicio = linha_inicio - 1;
                                                        }
                                                    }

                                                    linha_token = linha_inicio;
                                                    coluna_token = column_number;
                                                    houve_erro_lexico = 1;
                                                    fprintf(yyout, "Erro: comentário de múltiplas linhas iniciado na linha %d e coluna %d não foi fechado.\n", linha_inicio,column_number);
                                                    return ERRO_LEX;
                                                }
{comentario_uma_linha}          {   }

    /* Palavras reservadas e tipos da linguagem. */
"if"            { return token(IF); } // IF
"else"          { return token(ELSE); } // ELSE
"while"         { return token(WHILE); } // WHILE
"print"         { return token(PRINT); } // PRINT
"read"          { return token(READ); } // READ

    /* Operadores aritméticos. Cada token leva a grafia usada para gerar o IR. */
"+"             { return operador(MAIS, "+"); } // MAIS
"-"             { return operador(MENOS, "-"); } // MENOS
"*"             { return operador(MULT, "*"); } // MULT
"/"             { return operador(DIV, "/"); } // DIV
"%"             { return operador(MOD, "%"); } // MOD

    /* A posição de = permite apontar uma atribuição de tipo incompatível. */
"="             { return operador(ATRIBUICAO, "="); } // ATRIBUICAO
 
    /* Operadores lógicos. */
"&&"            { return token(E); } // E
"||"            { return token(OU); } // OU
"!"             { return token(NAO); } // NAO

    /* Símbolos de pontuação. */
";"             { return token(PONTO_VIRGULA); } // PONTO_VIRGULA
","             { return token(VIRGULA); } // VIRGULA
"("             { return token(ABRE_PARENTESES); } // ABRE_PARENTESES
")"             { return token(FECHA_PARENTESES); } // FECHA_PARENTESES
"{"             { return token(ABRE_CHAVES); } // ABRE_CHAVES
"}"             { return token(FECHA_CHAVES); } // FECHA_CHAVES

    /* Igualdade e ordem têm tokens distintos para o parser aplicar a precedência.
     * Dentro de cada grupo, a grafia identifica a operação exata no IR. */
{relop_igualdade} {
                    if (yytext[0] == '=') {
                        return operador(RELOP_IGUALDADE, "==");
                    }
                    return operador(RELOP_IGUALDADE, "<>");
                }
{relop_ordem}   {
                    if (yytext[0] == '<') {
                        if (yyleng == 1) {
                            return operador(RELOP_ORDEM, "<");
                        }
                        return operador(RELOP_ORDEM, "<=");
                    }
                    if (yyleng == 1) {
                        return operador(RELOP_ORDEM, ">");
                    }
                    return operador(RELOP_ORDEM, ">=");
                }

    /* TIPO serve para int e float. O atributo indica qual tipo declarar. */
{tipo}          {
                    if (yytext[0] == 'i') {
                        yylval.tipo = INTEIRO;
                    } else {
                        yylval.tipo = DECIMAL;
                    }
                    return token(TIPO);
                } // TIPÓ

{id}            {
                    int valor_token_id = inserir_tabela(yytext);

                    linha_token = yylineno;
                    coluna_token = column_number;

                    /* Valores negativos indicam falha no cadastro. Se o índice
                     * for válido, o parser recebe o índice e a posição no arquivo. */
                    if (valor_token_id == -1) {
                        houve_erro_lexico = 1;
                        fprintf(yyout, "Erro: número máximo de IDs atingido (%d) na linha %d e coluna %d. Entrada -> \"%s\"\n", MAX_IDS, yylineno, column_number, yytext);
                        column_number = column_number + yyleng;
                        return ERRO_LEX;
                    } else if(valor_token_id == -2) {
                        houve_erro_lexico = 1;
                        fprintf(yyout, "Erro: o identificador excede o limite de %d caracteres na linha %d e coluna %d. Entrada -> \"%s\"\n", MAX_TAMANHO_ID, yylineno, column_number, yytext);
                        column_number = column_number + yyleng;
                        return ERRO_LEX;
                    }
                    yylval.identificador.id = valor_token_id;
                    yylval.identificador.posicao.linha = linha_token;
                    yylval.identificador.posicao.coluna = coluna_token;
                    return token(ID);
                } // ID             
    /* Guarda a grafia fora de yytext, que muda na próxima leitura do Flex.
     * O código do token permite ao parser distinguir 10 de 10.0. */
{numero_inteiro} {
                    yylval.texto = guardar_texto(yytext);
                    return token(NUMERO_INTEIRO);
                } // NUMERO_INTEIRO
{numero_decimal} {
                    yylval.texto = guardar_texto(yytext);
                    return token(NUMERO_DECIMAL);
                } // NUMERO_DECIMAL

    /* Espaços e tabulações avançam a coluna; nova linha a reinicia. */
\n              { column_number = 1; }
{ws}            { column_number = column_number + yyleng; }

    /* Qualquer caractere não coberto pelas regras anteriores é um erro léxico. */
{other}         {
                    linha_token = yylineno;
                    coluna_token = column_number;
                    houve_erro_lexico = 1;
                    fprintf(yyout, "Erro léxico na linha %d e coluna %d. Entrada -> \"%s\"\n", yylineno, column_number, yytext);
                    column_number = column_number + yyleng;
                    return ERRO_LEX;
                }

    /* Integração: registra a posição do fim da entrada para yyerror. */
<<EOF>>        { linha_token = yylineno; coluna_token = column_number; return 0; }

%%
/*−−−−−−−−−−−−−−−−−−−−−−−− Funções auxiliares −−−−−−−−−−−−−−−−−−−−−−−−*/

/* Salva o início do token para yyerror e avança a coluna pelo tamanho (yyleng). */
int token(int codigo) {
    linha_token = yylineno;
    coluna_token = column_number;
    column_number = column_number + yyleng;
    return codigo;
}

/* Guarda a grafia e o início do operador no atributo que o parser vai receber. */
int operador(int codigo, const char *texto) {
    yylval.operador.texto = texto;
    yylval.operador.posicao.linha = yylineno;
    yylval.operador.posicao.coluna = column_number;
    return token(codigo);
}

/* Recupera a grafia pelo índice recebido no token ID. */
const char *nome_id(int id) {
    return tabela_simbolo[id].lexema;
}

void coluna_comentario_multilinha(void){
    /* Calcula a coluna após um comentário que pode conter novas linhas. */
    for(int i=0; i<yyleng; i = i + 1){
        if(yytext[i]=='\n'){
            column_number = 1;
        }else{
            column_number = column_number + 1;
        }
    }
}

int inserir_tabela(char *lexema){
    /* Reutiliza um ID existente ou insere um novo identificador. */
   
    for(int i=0; i<posicao; i = i + 1){
        if(strcmp(tabela_simbolo[i].lexema, lexema) == 0){
            return i;
        }
    }

    if(posicao>=MAX_IDS){
        return -1;
    }

    if(strlen(lexema) > MAX_TAMANHO_ID) return -2;

    strncpy(tabela_simbolo[posicao].lexema, lexema, sizeof(tabela_simbolo[posicao].lexema) - 1);
    /* Reserva o último caractere para encerrar a string. */
    tabela_simbolo[posicao].lexema[sizeof(tabela_simbolo[posicao].lexema) - 1] = '\0';
    posicao = posicao + 1;
    return posicao - 1;
} 

void imprimir_tabela_simbolos() {
    /* Exibe os IDs criados durante a análise. */
    printf("\n===== TABELA DE SÍMBOLOS =====\n");
    printf("%-5s | %-30s\n", "ID", "LEXEMA");
    printf("--------------------------------------\n");

    for (int i = 0; i < posicao; i = i + 1) {
        printf("%-5d | %-30s\n", i, tabela_simbolo[i].lexema);
    }

    printf("--------------------------------------\n");
}
