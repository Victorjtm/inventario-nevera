# Prompt para crear una receta con otra IA

Sirve para pedir a cualquier IA (ChatGPT, Gemini, Claude…) una receta en el formato que lee la app y cargarla en **Mis recetas**.

## Cómo usarlo

1. En la app, **Mis recetas → Importar → Copiar instrucciones para la IA** (o copia el bloque de abajo).
2. Pégalo en la IA y escribe al final la receta que quieres, por ejemplo: «cocido madrileño para 6».
3. La IA devuelve un JSON (o un archivo `receta.json`).
4. Pásalo al móvil y en **Mis recetas → Importar**:
   - **Abrir archivo**: el `receta.json` que te has mandado (WhatsApp, correo, Drive, Descargas…).
   - **Pegar el texto**: si has copiado el JSON.
5. La app enseña la receta, la guardas y queda en Mis recetas como las demás: marca «Lo tienes» o «Hay que comprarlo» con tu nevera y puedes añadir lo que falta a la lista.

La app es tolerante: acepta el JSON aunque la IA lo envuelva en un bloque ```json o en texto, y corrige unidades habituales («gr», «cda», «litros»). Una unidad que no conoce (p. ej. «taza») se guarda en la nota del ingrediente.

## Prompt

```text
Eres un cocinero doméstico español. Te voy a pedir una receta y tienes que devolverla SOLO como un JSON válido, sin texto antes ni después y sin comentarios, para importarla en mi app de cocina. Si puedes crear archivos, dámelo como un archivo llamado receta.json; si no, escribe solo el JSON.

Formato exacto (es un ejemplo: cambia los valores por los de mi receta):

{
  "formato": "inventario-nevera/receta",
  "version": 1,
  "titulo": "Lentejas estofadas con chorizo",
  "resumen": "Lentejas de toda la vida con verduras y chorizo.",
  "comensales": 4,
  "tiempoMinutos": 50,
  "dificultad": "facil",
  "kcalRacion": 560,
  "ingredientes": [
    { "nombre": "lentejas pardinas", "nombreGenerico": "lenteja", "familia": "despensa_seca", "cantidad": 300, "unidad": "g", "nota": null },
    { "nombre": "chorizo", "nombreGenerico": "chorizo", "familia": "carne_pescado", "cantidad": 150, "unidad": "g", "nota": "en rodajas" },
    { "nombre": "cebolla", "nombreGenerico": "cebolla", "familia": "verdura", "cantidad": 1, "unidad": "ud", "nota": "picada fina" },
    { "nombre": "ajo", "nombreGenerico": "ajo", "familia": "verdura", "cantidad": 2, "unidad": "diente", "nota": null },
    { "nombre": "aceite de oliva virgen extra", "nombreGenerico": "aceite de oliva", "familia": "salsas_condimentos", "cantidad": 2, "unidad": "cucharada", "nota": null },
    { "nombre": "sal", "nombreGenerico": "sal", "familia": "salsas_condimentos", "cantidad": null, "unidad": "al_gusto", "nota": null }
  ],
  "pasos": [
    { "texto": "Pica la cebolla y los ajos.", "minutos": 5 },
    { "texto": "Sofríe la cebolla y el ajo en el aceite a fuego medio.", "minutos": 8 },
    { "texto": "Añade el chorizo, las lentejas y cubre con agua. Cuece a fuego suave.", "minutos": 35 },
    { "texto": "Prueba, ajusta de sal y deja reposar antes de servir.", "minutos": 2 }
  ]
}

Reglas:
1. "formato" y "version" siempre exactamente como en el ejemplo.
2. "titulo": máximo 80 caracteres. "resumen": una frase de máximo 160 caracteres.
3. "comensales": número entero entre 1 y 12. Todas las cantidades son para ese número de personas.
4. "tiempoMinutos": tiempo total en minutos (entero) o null si no lo sabes.
5. "dificultad": "facil", "media" o "dificil" (sin tildes).
6. "kcalRacion": calorías estimadas de UNA ración (entero). Sé realista con el aceite, la nata, el queso y los embutidos.
7. "ingredientes" (máximo 30), cada uno con:
   - "nombre": como lo dirías en la receta; puede llevar detalle ("tomate maduro").
   - "nombreGenerico": el ingrediente en español, singular, minúsculas, sin marca, sin tamaño ni preparación ("tomate", "pechuga de pollo", "aceite de oliva", "leche").
   - "familia": SOLO una de estas: lacteos, carne_pescado, fruta, verdura, bebidas, huevos, panaderia, conservas, salsas_condimentos, congelados, despensa_seca, snacks, otros.
   - "unidad": SOLO una de estas: g, kg, ml, l, ud, diente, cucharada, cucharadita, pizca, al_gusto.
   - "cantidad": número (con punto para decimales: 0.5). null solo si la unidad es "al_gusto".
   - "nota": texto corto ("picada fina") o null.
8. "pasos" (máximo 20): en orden, uno por acción, en segunda persona ("Pela las patatas"). "minutos": entero o null.
9. Español de España y unidades métricas (nada de tazas ni onzas).
10. Si te pido varias recetas, devuelve un único JSON así: { "formato": "inventario-nevera/receta", "version": 1, "recetas": [ ... ] }, con cada receta como la del ejemplo pero sin "formato" ni "version".

Mi receta: [escribe aquí la receta que quieres]
```
