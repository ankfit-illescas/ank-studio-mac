# Image Studio — registro de avance

## Fase 1 (hecha y probada)
- Documentos: Nuevo (presets 1080×1350, 1080×1920, 1080×1080, 1920×1080, A4 300 ppp = 2480×3508), Abrir PNG/JPEG/HEIC/TIFF (con orientación EXIF), pestañas, recientes (quitar no borra), soltar fotos (lienzo = capa nueva).
- Vista: zoom (⌘0, ⌘1, ⌘+/−, pellizco, ⌥ rueda), mano (H / espacio), damero solo en transparencia, gris neutro alrededor.
- Capas raster: nueva, duplicar, borrar, subir/bajar, ocultar, bloquear, renombrar, opacidad, 16 modos de fusión (Core Graphics), mover (V, flechas 1/10 px).
- Selección rectangular y elíptica: nueva/añadir/restar/intersecar, calar, ⌘A, ⌘D, ⇧⌘I, Supr borra, ⌥Supr rellena.
- Pincel y borrador: impresiones interpoladas por distancia, opacidad ≠ flujo, dureza, respeta selección, ⇧ clic une con el punto anterior, [ ] tamaño.
- Máscaras de capa: añadir (con selección revela esa zona, ⌥ al revés), pintar en la máscara, activar/desactivar, aplicar, eliminar.
- Cuentagotas (⌥ = fondo).
- Historial por regiones de píxeles + estructura + selección; un arrastre = un paso.
- Formato propio `.creankimg` (JSON + PNG por capa y máscara), guardado atómico con comprobación; exportar PNG y JPEG (exportar no quita el «*»).

## Pruebas automáticas (Tests/ANKStudioTests, apartado Image Studio)
- testImageMilestone: pintar → máscara oculta → guardar → reabrir → recuperar con la máscara; exportar PNG/JPEG.
- testBrushOpacityVsFlowAndUndo: opacidad 30 % ida y vuelta = 77/255; levantando = 131; flujo 30 % = 254; 11 operaciones deshechas = estado inicial exacto, rehechas = final exacto.
- testSelectionsAndEraser: elipse, resta, pintar fuera de la selección, borrador 50 %, mover capa.
- testOpenPhotoWithOrientation: EXIF 6 abre girada; archivo truncado da error sin colgarse.

## Pendiente (siguiente paso exacto)
Fase 2: lazo y lazo poligonal, varita mágica, transformación libre (⌘T), recorte (C), guías y reglas, tampón (S) y corrector puntual (J), bote de pintura y degradado (G), atajos temporales manteniendo la tecla.
Después: Fase 3 (texto editable por capas, formas, pluma, estilos de capa, grupos, mesas de trabajo, objetos inteligentes), Fase 4 (capas de ajuste, filtros, perfiles, PSD), Fase 5 (enlace con el vídeo, acciones, IA opcional).

## Fase 2 — hecha (2026-12-17)

- Arreglos: ⌘C / ⌘X / ⌘V (portapapeles del sistema; pega en el mismo sitio), ⇧⌘C copiar combinado,
  ⌘J capa vía copiar, ⇧⌘J capa vía cortar, ⌘T transformación libre (escalar, girar, mover; Intro aplica, Esc cancela),
  mover el contorno de la selección arrastrando dentro, menú del botón derecho en el lienzo.
- Herramientas: lazo (L), lazo poligonal (⇧L), varita mágica (W), recortar (C, proporciones y tercios),
  tampón de clonar (S, ⌥ clic = origen, alineado), corrector puntual (J), bote de pintura (G), degradado (⇧G).
- Teclas «con muelle»: mantener la tecla de una herramienta más de 0,35 s y soltar vuelve a la anterior.
- Selecciones: ahora se guardan como máscara y el contorno se calcula de ella (las sumas/restas son exactas).
- Pruebas: testLayerViaCopyCutAndSelectionMove, testFreeTransform, testWandBucketGradientCrop,
  testLassoPolygonSelection, testCloneAndHeal.

Siguiente: Fase 3.
