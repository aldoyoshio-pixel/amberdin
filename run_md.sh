#!/bin/bash
export CUDA_VISIBLE_DEVICES=0

echo "🔍 Revisando TODO el historial de la dinámica (Preparación y Producción)..."

# ==========================================
# FASE 1: PREPARACIÓN (Min, Heat, Equil)
# ==========================================

# 1. Minimización 1
if grep -q "Total wall time" "min1.out" 2>/dev/null; then
    echo "✅ min1 completado."
else
    echo "⏳ Corriendo min1..."
    pmemd.cuda -O -i min1.in -o min1.out -p system.prmtop -c system.inpcrd -r min1.rst7 -ref system.inpcrd
    if ! grep -q "Total wall time" "min1.out"; then echo "❌ Error en min1."; exit 1; fi
fi

# 2. Minimización 2
if grep -q "Total wall time" "min2.out" 2>/dev/null; then
    echo "✅ min2 completado."
else
    echo "⏳ Corriendo min2..."
    pmemd.cuda -O -i min2.in -o min2.out -p system.prmtop -c min1.rst7 -r min2.rst7
    if ! grep -q "Total wall time" "min2.out"; then echo "❌ Error en min2."; exit 1; fi
fi

# 3. Calentamiento
if grep -q "Total wall time" "heat.out" 2>/dev/null && ! grep -q "NaN" "heat.out" 2>/dev/null; then
    echo "✅ Calentamiento completado."
else
    echo "🔥 Calentando motores súper suave..."
    pmemd.cuda -O -i heat.in -o heat.out -p system.prmtop -c min2.rst7 -r heat.rst7 -ref min2.rst7 
    
    # NUEVA TRAMPA: Revisa si hay NaN o si no terminó bien
    if ! grep -q "Total wall time" "heat.out" || grep -q "NaN" "heat.out"; then 
        echo "❌ ¡Explosión detectada! (NaN en heat.out). Abortando."
        exit 1
    else 
        echo "✅ Calentamiento completado sin explosiones."
    fi
fi
# 4. Equilibración
if grep -q "Total wall time" "equil.out" 2>/dev/null && ! grep -q "NaN" "equil.out" 2>/dev/null; then
    echo "✅ Equilibración completada."
else
    echo "⚖️ Equilibrando la presión a 1 bar..."
    # AQUI ESTA EL CAMBIO: Agregamos -ref heat.rst7 al final antes del &
    pmemd.cuda -O -i equil.in -o equil.out -p system.prmtop -c heat.rst7 -r equil.rst7 -ref heat.rst7 
    
    if ! grep -q "Total wall time" "equil.out" || grep -q "NaN" "equil.out"; then 
        echo "❌ Error en equilibración."; exit 1; 
    else 
        echo "✅ Equilibración completada."; 
    fi
fi
if grep -q "Total wall time" "equil.out" 2>/dev/null && ! grep -q "NaN" "equil.out" 2>/dev/null; then
    echo "✅ Equilibración completada."
else
    echo "⚖️ Equilibrando la presión a 1 bar..."
    # AQUI ESTA EL CAMBIO: Agregamos -ref heat.rst7 al final antes del &
    pmemd.cuda -O -i equil.in -o equil.out -p system.prmtop -c heat.rst7 -r equil.rst7 -ref heat.rst7 
    
    if ! grep -q "Total wall time" "equil.out" || grep -q "NaN" "equil.out"; then 
        echo "❌ Error en equilibración."; exit 1; 
    else 
        echo "✅ Equilibración completada."; 
    fi
fi

# ==========================================
# FASE 2: PRODUCCIÓN (Los 50 ns en bloques)
# ==========================================

TOTAL_BLOCKS=2
PREV="equil"
START=1

echo "🔍 Revisando bloques de producción..."

# 1. Forense Automático (A prueba de NaNs)
for i in $(seq 1 $TOTAL_BLOCKS); do
    # Revisamos que tenga el "Total wall time" Y QUE NO TENGA "NaN"
    if grep -q "Total wall time" "md_$i.out" 2>/dev/null && ! grep -q "NaN" "md_$i.out" 2>/dev/null; then
        echo "✅ Bloque $i de 10ns completado y limpio."
        PREV="md_$i"
        START=$((i + 1))
    else
        break
    fi
done

if [ $START -gt $TOTAL_BLOCKS ]; then
    echo "🎉 ¡Toda la dinámica de 50ns ya terminó, pa! Vámonos a los análisis."
    exit 0
fi

echo "🚀 Retomando la chamba desde el bloque $START..."

# 2. Ciclo de Producción
for i in $(seq $START $TOTAL_BLOCKS); do
   echo "🏃‍♂️ Corriendo bloque $i de 10ns..."
   
   # OJO: En la producción libre ya no usamos restricciones (ntr=0), 
   # por lo tanto, aquí NO SE PONE la bandera -ref.
   pmemd.cuda -O -i md.in -o md_$i.out -p system.prmtop -c ${PREV}.rst7 -r md_$i.rst7 -x md_$i.nc 
   
   # Validar si explotó mientras no veíamos (Falta de tiempo, apagón o NaNs)
   if ! grep -q "Total wall time" "md_$i.out" || grep -q "NaN" "md_$i.out"; then
       echo "❌ Error, apagón o explosión (NaN) detectado en el bloque $i. Abortando misión."
       exit 1
   fi
   
   echo "✅ Bloque $i finalizado exitosamente."
   PREV="md_$i"
done

echo "🏆 ¡Sobrevivimos! Dinámica de $TOTALBLOCKS*10 ns finalizada con éxito."
